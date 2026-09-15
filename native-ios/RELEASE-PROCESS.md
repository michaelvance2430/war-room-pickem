# Native iOS release verification

Each release starts from the previous shipped/submitted commit in a dedicated release branch. List every approved change in `release-contract.json`, including source commits and live dependencies. Record held features explicitly; do not assume another worktree's changes reached the release branch.

1. Review the exact diff and update the release contract, version, build number and release notes together.
2. Run the native tests, release metadata checks, server regression checks and release-gate tests on this source.
3. Retrieve the live Edge Function source and metadata plus migration inventory through authenticated Supabase tooling. Compare function contents with the release sources. Verify actual behavior and permissions; never use a deployment command's success alone as acceptance evidence.
4. Commit all release source. Create ignored `.release-evidence.json` with `project_id`, UTC `verified_at`, `source_sha256` from `python3 scripts/verify-ios-release.py --fingerprint`, live `functions` keyed by name (version/status/verify_jwt/source_sha256), applied migration names, and passing `checks` named in the contract. Only record checks actually completed against this source. Never put credentials or member data in evidence. Evidence expires after 24 hours and source changes invalidate it.
5. Run `python3 scripts/verify-ios-release.py`. Xcode also runs this gate during Archive, blocks on missing/stale/mismatched evidence and embeds `ReleaseProvenance.json` in the signed application. The phase is deliberately always run during archive; a reused build directory cannot skip it.
6. Before export/upload, run `python3 scripts/verify-ios-release.py --verify-archive /absolute/path/WarRoom.xcarchive`. Confirm bundle ID, signing team/certificate, production entitlements, and the exported IPA's build identity and embedded receipt. Record archive/IPA hashes separately.
7. Verify Apple processing, selected build, review submission and release mode separately. An upload is not a public release. If replacing a pending submission, obtain approval for that concrete replacement after the candidate is ready.

For this repair, Build 33 contains Build 32 plus submit-to-unlock Top 12 UI/server integration and this release gate. The previously held password eye and Locker Room reply/photo features remain on the next-feature branch; their own release dependencies must be verified before inclusion. The repair contract explicitly rejects their commits. When the gate is merged into the next-feature branch, archiving must stay blocked until that branch receives its own build number, reviewed scope and verified dependencies.

The gate is a reproducible guard against omissions, stale deployments and wrong archives. It does not replace honest evidence collection, runtime testing or review, and cannot promise that all future defects are impossible.
