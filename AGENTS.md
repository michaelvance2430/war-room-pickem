# War Room — agent engineering rules

## Native iOS releases

Follow `native-ios/RELEASE-PROCESS.md` for every archive and upload. Maintain the release contract's required changes, held changes and live dependencies. Never disable the Xcode release gate or fabricate passing evidence to obtain an archive. Verify the signed archive's embedded provenance against the tested source before uploading. A local change, server deployment, archive, upload, review submission and public release are separate states and must be reported separately.

## Source control (mandatory)

**No task is considered complete until it exists on `origin/main`.**

“Done” means all of the following:

1. Code implemented
2. Project builds successfully (e.g. `tsc --noEmit` / existing sanity checks)
3. Relevant tests or smoke checks run when they exist
4. Changes committed with a meaningful message
5. **Commit pushed to `main`**
6. Push verified (`main` matches `origin/main`)
7. Report block returned to the user

### After every completed implementation

```text
Branch:
main

Commit:
<hash>

Remote:
origin/main

Push Status:
SUCCESS
```

### Do not

- Leave completed work only in a local repository
- Stop after creating a local commit
- Claim the work is finished if the push did not succeed

### If push fails

1. Stop
2. Explain exactly why
3. Include the full Git error message
4. Do not claim finished until the push issue is resolved or the user explicitly says not to push

### Exceptions

If the repo is intentionally detached, push is impossible, or the user forbids push, state that clearly **before** ending the task.

## Why

Local-only commits are not backed up, can be lost, hide what is deployed, and make rollback/compare harder. Remote `main` is the single source of truth for War Room launch work.

## Foundry (engineering contract)

**Canonical product definition:** [`docs/WAR-ROOM-FOUNDRY.md`](./docs/WAR-ROOM-FOUNDRY.md)

Foundry is **not** the player product. It is the internal workshop that proves production will work **before** production uses it.

When shipping a major feature, always ask:

> **How do we prove it works in Foundry before we trust it in War Room?**

| Do | Don’t |
|----|--------|
| Put creator tools, resets, simulators in Foundry | Add creator convenience to player/commissioner UI |
| Drive the **real** scoring / standings / Moments / Gazette path | Invent fake standings-only simulators |
| Allow Foundry to be dense/ugly | Compromise War Room simplicity for lab controls |
| Isolate permanent side effects to test leagues | Engrave or close real seasons from casual Foundry clicks |

## P0 navigation stability (SAFE NAV)

Until plain-app navigation is proven stable:

1. Prefer **`SAFE_NAV_DEFAULT = true`** in `src/lib/safe-nav.ts` (auto Moments, coaching UI, nonessential full-screens off).
2. Never ship a full-screen layer with `pointer-events: auto` that can linger after dismiss.
3. Every modal/moment must clean up on unmount; body scroll locks must expire.
4. Escape + route change must call recovery (`recoverNavigation` / `forceUnlockAllChrome`).
5. Do not re-enable auto Moments / coaching until multi-minute nav regression passes.
6. **Never show SAFE NAV / Unlock UI / recovery banners in the product.** Recovery is invisible. Console only: `window.__wrRecoverNav()`. Opt-in debug UI: `localStorage warroom-safe-nav-ui=1` or `warroom-nav-diag=1`.

Creator re-enable Moments on one browser only:

```js
localStorage.setItem("warroom-safe-nav-off", "1"); location.reload();
```

## War Room Moments — stable baseline freeze

**Last known-good Moments interaction baseline**

| Field | Value |
|--------|--------|
| Tag | `war-room-moments-stable-baseline` |
| SHA | `b9989ba29d1d89756a6f29121df4bdffc2f29daa` |
| Doc | `docs/WAR-ROOM-MOMENTS-STABLE-BASELINE.md` |

**Freeze rules**

1. Do **not** modify shared presenter (`src/lib/moments/presenter.ts`), body-lock ownership (`acquireBodyLock` / `unlockIfOrphanedLock` in `smooth.ts`), or Moment cleanup contracts without **explicit founder approval**.
2. Future Moments: **one feature → one commit → one production test**.
3. If navigation/scrolling breaks: restore this baseline first, then re-apply a smaller fix.
4. Do not stack multiple unverified presenters on this baseline.

```bash
git checkout war-room-moments-stable-baseline
# or
git reset --hard b9989ba29d1d89756a6f29121df4ba...  # use full SHA from tag
```
