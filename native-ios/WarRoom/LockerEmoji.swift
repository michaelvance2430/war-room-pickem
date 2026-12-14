import SwiftUI

/// PostgreSQL char_length counts Unicode scalars. Never cut a composed emoji to fit.
enum LockerTextPolicy {
    static let limit = 280
    static func length(_ text: String) -> Int { text.unicodeScalars.count }
    static func fitted(_ text: String) -> String {
        var result = ""
        var count = 0
        for character in text {
            let size = character.unicodeScalars.count
            guard count + size <= limit else { break }
            result.append(character)
            count += size
        }
        return result
    }
    static func isReaction(_ text: String) -> Bool {
        guard text.count == 1, text.unicodeScalars.count <= 16 else { return false }
        return text.unicodeScalars.contains { $0.properties.isEmoji && $0.value > 127 }
            || text.unicodeScalars.contains { $0.value == 0x20E3 }
    }
    static func reactions(existing: [String]) -> [String] {
        var result = ["😂", "🔥", "💀", "🤡"]
        for emoji in existing where !result.contains(emoji) { result.append(emoji) }
        return result
    }
}

struct LockerEmojiPicker: View {
    let onSelect: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var emoji = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Text("Choose any emoji from your iPhone keyboard.")
                    .font(.headline).multilineTextAlignment(.center)
                Text("Tap the smiley face or globe on your keyboard, then choose one emoji.")
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                TextField("Emoji", text: $emoji)
                    .font(.system(size: 42)).multilineTextAlignment(.center)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focused).accessibilityIdentifier("locker-reaction-input")
                    .onChange(of: emoji) { _, value in
                        if value.count > 1 { emoji = String(value.suffix(1)) }
                    }
                Button("Add reaction") {
                    guard LockerTextPolicy.isReaction(emoji) else { return }
                    onSelect(emoji)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!LockerTextPolicy.isReaction(emoji))
                Spacer(minLength: 0)
            }
            .padding(24)
            .navigationTitle("React to post").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium, .large])
    }
}
