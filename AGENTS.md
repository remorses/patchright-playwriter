# patchright-playwriter

This repo produces `@playwriter/patchright-core`, a package that combines patchright's stealth patches (undetected Playwright) with playwriter's custom extensions (targetId/sessionId, getExistingCDPSession, onMouseAction, etc.).

## how it works

The build pipeline applies two layers of patches on upstream Playwright:

1. **patchright patches** (ts-morph, from `driver_patches/` and `patchright-nodejs/`) — removes `Runtime.enable`, `Console.enable`, fixes Chrome flags, injects init scripts via route interception, CSP bypass, closed shadow root access
2. **playwriter.patch** (git diff) — adds our playwriter APIs on top of the patchright-patched source

The `playwriter.patch` file is the single source of truth for our additions. It is applied with `git apply` after patchright's ts-morph patches run.

## building locally

```bash
# full rebuild from scratch (clones playwright, applies all patches, builds)
bash utils/rebuild_local_package.sh  # Playwright version is pinned in the script (PLAYWRIGHT_VERSION overrides)

# the built package is at:
# playwright/packages/playwright-core/
```

## publishing

```bash
# after building, publish from the playwright-core package directory
cd playwright/packages/playwright-core
npm publish --access=public
```

The package name is `@playwriter/patchright-core`. Version follows the pattern `{playwright-version}-playwriter.{n}`, e.g. `1.66.1-playwriter.1`.

Bump the version in `playwright/packages/playwright-core/package.json` before publishing. The rebuild script does NOT auto-bump; you set it manually or via the playwriter.patch.

## syncing with latest patchright

When patchright releases a new version (they track upstream Playwright automatically):

1. Pull latest patchright changes:
```bash
git remote add upstream https://github.com/Kaliiiiiiiiii-Vinyzu/patchright.git  # if not already
git fetch upstream main
git merge upstream/main
```

2. Update the pinned `PLAYWRIGHT_VERSION` in `utils/rebuild_local_package.sh` to the version patchright's latest release targets. Never use the newest Playwright release before patchright supports it: playwriter.patch only applies to the version it was made on.

3. Rebuild:
```bash
bash utils/rebuild_local_package.sh
```

4. If `playwriter.patch` fails to apply cleanly, resolve conflicts manually:
```bash
cd playwright
# 3-way merge finds the old base blobs when the previous build commits are still in this clone
git apply --3way ../playwriter.patch
# fix .rej files manually, then:
find . -name '*.rej' -delete
git add -A && git commit -m 'playwriter patches'
```

5. Regenerate the patch from the resolved state:
```bash
cd playwright
# find the patchright commit (the one before playwriter patches)
git log --oneline | head -5
# generate new patch from patchright base to current HEAD
git diff <patchright-commit>..HEAD > ../playwriter.patch
```

6. Commit and push the updated `playwriter.patch`.

## applying new playwriter fork changes

When new features or fixes are added to the playwriter Playwright fork (`remorses/playwright`, branch `playwriter` in the `playwriter` repo's submodule):

1. Find the date or commit of the last sync. Check the playwriter.patch header or git log:
```bash
# in the playwriter repo, check last relevant commits
cd /path/to/playwriter/playwright
git log --oneline --since="2025-06-01" -- packages/playwright-core/src/
```

2. Generate a diff of new changes since the last sync:
```bash
cd /path/to/playwriter/playwright
# find the merge base with upstream
BASE=$(git merge-base HEAD upstream/main)
# generate diff of only src changes
git diff $BASE..HEAD -- packages/playwright-core/src/ > /tmp/new-playwriter-changes.patch
```

3. In this repo, rebuild, then apply the new diff on the patchright-patched source:
```bash
cd /path/to/patchright-playwriter
bash utils/rebuild_local_package.sh  # rebuilds with current playwriter.patch
cd playwright
git apply --reject /tmp/new-playwriter-changes.patch
# resolve any .rej files
```

4. Regenerate playwriter.patch from the new state (see step 5 in "syncing with latest patchright" above).

## what patchright patches do (for context)

- **Remove `Runtime.enable`** — avoids bot detection via CDP leak. JS runs in isolated execution contexts instead.
- **Remove `Console.enable`** — disables console API entirely (console.log monitoring won't work).
- **Chrome flags** — removes `--enable-automation`, adds `--disable-blink-features=AutomationControlled`.
- **Init script injection** — uses route interception to inject `<script>` tags into HTML responses instead of `Page.addScriptToEvaluateOnNewDocument`.
- **CSP bypass** — rewrites Content-Security-Policy headers and meta tags to allow injected scripts.
- **Closed shadow root access** — pierces closed shadow DOMs for selectors and XPath.

## what playwriter.patch adds

- every evaluate API (`evaluate`, `evaluateHandle`, `evaluateAll`, `$eval`, `$$eval`, `waitForFunction`, on page, frame, locator, handle and worker) defaults `isolatedContext` to `false`: the main world, like Playwright. Upstream patchright defaults to `true` ("less detection points", patchright#49). A main-world evaluate leaks nothing by itself; only page hooks on the APIs it touches see it. Pass `{ isolatedContext: true }` in the options for the isolated world. The option is typed in `utils/generate_types/overrides.d.ts`, because upstream adds it in `patchright_rebranding.ts`, which this build does not run
- `page.targetId()` / `page.sessionId()` / `frame.frameId()` — CDP identifiers
- `context.getExistingCDPSession(page)` — reuse internal CDP session (critical for relay)
- `page.onMouseAction` — callback before each mouse action (for ghost cursor)
- `locator.selector()` — expose internal selector string
- Better timeout error messages with actionability failure reasons
- `util.inspect` fix preventing env var leaks from ChannelOwner
- Dialog close race condition handling for shared tabs
- colorScheme defaults to `no-override` for connectOverCDP
- `browserType.runWithAbortSignal(signal, fn)`: built on Playwright's native per-call `signal` (zone slot `abortSignal`)
- binding calls are answered only by the client that exposed the binding (shared tabs)
- contexts replayed by a `Runtime.enable` from another client or from `getLatestLogs` keep their `main`/`utility` registration (otherwise exposed functions fail with "Assertion error")
- API-mode recorder: no overlay, no highlight loop, no full-page ARIA walk per action, focused-input selector cache, `setInputFiles`, one PollingRecorder per document, 1 s bound in `extendInjectedScript`
- `recorderEvent` carries `frame: { pageAlias, framePath }`; the api recorder reports actions live (no 500 ms buffer) and merges double clicks as `actionUpdated`
- `onMouseAction` is awaited only when set, so a plain dblclick keeps upstream event order

This package is on Playwright 1.66.1. The playwriter fork (`remorses/playwright`, branch `playwriter`) may be on an older version: new fork commits apply here with `git apply -3` from `git format-patch`, resolve conflicts by hand.

The release workflows are upstream patchright's. In this fork they never apply playwriter.patch, never publish to npm and never open PRs; `patchright_release.yml` has no schedule and only runs on manual dispatch to check a new Playwright version.
