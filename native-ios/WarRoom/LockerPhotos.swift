import SwiftUI
import ImageIO
import UIKit

struct LockerPhotoError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

// Both current attachments and the web client's legacy WR_IMG posts use this
// private, league-scoped object layout. Never fetch a URL supplied in a post.
enum LockerPhotoPolicy {
    static let maxBytes = 6 * 1024 * 1024

    static func validPath(_ path: String, leagueId: UUID, userId: UUID) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0] == leagueId.uuidString.lowercased(),
              parts[1] == userId.uuidString.lowercased() else { return false }
        let file = parts[2].split(separator: ".", omittingEmptySubsequences: false)
        return file.count == 2 && UUID(uuidString: String(file[0])) != nil
            && ["jpg", "jpeg", "png", "webp", "gif", "heic", "heif"].contains(String(file[1]).lowercased())
    }

    static func prepare(_ data: Data) throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2048,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary),
              let jpeg = UIImage(cgImage: thumbnail).jpegData(compressionQuality: 0.82),
              jpeg.count <= maxBytes else {
            throw LockerPhotoError(message: "That photo could not be prepared. Choose another image.")
        }
        // Rendering a fresh JPEG also drops location and other source metadata.
        return jpeg
    }
}

extension SupabaseAPI {
    static func uploadLockerPhoto(token: String, leagueId: UUID, userId: UUID, jpeg: Data) async throws -> String {
        guard !jpeg.isEmpty, jpeg.count <= LockerPhotoPolicy.maxBytes else {
            throw LockerPhotoError(message: "The photo must be smaller than 6 MB.")
        }
        let path = "\(leagueId.uuidString.lowercased())/\(userId.uuidString.lowercased())/\(UUID().uuidString.lowercased()).jpg"
        var request = lockerPhotoRequest(token: token, path: path)
        request.httpMethod = "POST"
        request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        request.httpBody = jpeg
        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw LockerPhotoError(message: "The photo could not upload. Your draft is still here; try again.")
        }
        return path
    }

    static func lockerPhoto(token: String, path: String) async throws -> Data {
        var request = lockerPhotoRequest(token: token, path: path)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              data.count <= LockerPhotoPolicy.maxBytes else {
            throw LockerPhotoError(message: "Photo unavailable")
        }
        return data
    }

    private static func lockerPhotoRequest(token: String, path: String) -> URLRequest {
        let route = "storage/v1/object/locker-media/"
        var request = URLRequest(url: SupabaseConfiguration.baseURL.appending(path: route + path))
        request.setValue(SupabaseConfiguration.publishableKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }
}

struct LockerPhotoView: View {
    @EnvironmentObject private var auth: AuthStore
    let path: String
    @State private var image: UIImage?
    @State private var failed = false
    @State private var expanded = false
    @State private var attempt = 0

    var body: some View {
        Group {
            if let image {
                Button { expanded = true } label: {
                    Image(uiImage: image).resizable().scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 260)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open posted photo")
            } else if failed {
                Button { attempt += 1 } label: {
                    Label("Photo unavailable · Retry", systemImage: "arrow.clockwise")
                }.font(.caption)
            } else {
                ProgressView("Loading photo…").frame(height: 100)
            }
        }
        .task(id: "\(path)-\(attempt)") {
            image = nil
            failed = false
            guard let token = auth.token else { failed = true; return }
            do {
                let data = try await SupabaseAPI.lockerPhoto(token: token, path: path)
                try Task.checkCancellation()
                image = UIImage(data: data)
                failed = image == nil
            } catch is CancellationError { }
            catch { failed = true }
        }
        .sheet(isPresented: $expanded) {
            NavigationStack {
                ZStack {
                    Color.black.ignoresSafeArea()
                    if let image { Image(uiImage: image).resizable().scaledToFit() }
                }
                .navigationTitle("Photo")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { expanded = false } } }
            }
        }
    }
}
