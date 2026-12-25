# Screenshot Tidy

A local SwiftUI utility for macOS 13 or newer. This is an MVP for testing a review workflow. Demand has not been validated.

## First session on the borrowed Mac

1. Copy this entire directory to a writable local folder. Keep the seven Swift files beside ScreenshotTidy.xcodeproj. There are no packages, generators, keys or server components.
2. Open ScreenshotTidy.xcodeproj in Xcode 15 or newer. Choose the shared ScreenshotTidy scheme and My Mac. Build with ⌘B. The project uses local ad hoc signing, generated Info.plists and Swift 5 language mode. No developer account is intended.
3. Run Product → Test (⌘U). The hosted XCTest target contains 22 tests. It creates images under a fresh temporary directory, cleans up only its fixtures and injects a simulated mover. No automated test should send anything to Trash.
4. Run with ⌘R. Start with an empty temporary folder, then add disposable synthetic images. Use only these fixtures for the checklist below. Record macOS and Xcode versions, compiler diagnostics, test results and visual observations.

Optional command-line equivalent from this directory with Xcode selected:

```sh
xcodebuild -project ScreenshotTidy.xcodeproj -scheme ScreenshotTidy -destination 'platform=macOS' build
xcodebuild -project ScreenshotTidy.xcodeproj -scheme ScreenshotTidy -destination 'platform=macOS' test
```

## Review workflow

Choose Folder (⌘O) accepts one or more folders and scans visible direct children only. Add Folders extends the current scope. Choosing a fresh set replaces it. The default English filename pattern accepts names such as “Screenshot 2025-03-12 at 09.30.04.png” and “Screen Shot 2025-03-12 at 9.30.04 AM.png”. It looks for the prefix, date shape, “ at ” and a nonempty suffix. It cannot prove a screenshot's origin. Renamed or localized captures may need **Include other images**. This opt-in resets when replacing the scope. Add Folders uses the existing scope settings. Supported extensions are PNG, JPG, JPEG and HEIC, case insensitive, subject to ImageIO decoding. No recursive scan, Photos integration or link traversal is intended. Files above 128 MiB, ambiguous Unicode names and unreadable candidates are skipped and reported.

### Backlog and exclusions

Open **Backlog** to see file counts and logical sizes by folder, plus each folder's staged estimate. Uncheck a folder or enter one case-insensitive filename substring to exclude matching names before decoding. Apply and Rescan rebuilds the entire review. Exclusions, staging, keepers and OCR results are session-only. Unavailable folders appear under skipped items. Duplicate folder paths and repeated folder identities do not create extra candidates.

Use the Old filter and stepper for age based on the **modification date**, initially 90 calendar days. The app does not read last-opened dates. Search matches filenames. Sorting by group brings matches together across included folders. A file's full path distinguishes it from same-name files elsewhere.

### Compare and protect

Highlight a row with the mouse or arrow keys. **Compare** (Command-K) opens a grouped item beside a peer. Switch groups when both labels appear, and use Compare with to inspect other members. Zoom and horizontal/vertical pan are shared. Drag either zoomed image or use the sliders. Reset returns to fit. Pan is relative to each image's overflow. Different crops may not line up and previews are limited to 1800 pixels on the long edge.

Mark **Keeper** explicitly. This unstages that item and blocks staging it until released. Multiple keepers are allowed. Each group touched by staged files requires a keeper, including both groups when labels overlap. A keeper in both satisfies both. Ungrouped files need no keeper. Releasing a keeper never stages it. Changing folders, exclusions or image scope and rescanning (Command-R) clears checks and keeper designations.

### Optional text rescue

**Find Links & Dates** is a per-image opt-in from preview or staged review. Vision reads only that verified preview on device. Foundation detects web links and dates in the recognized lines and displays unique original text. Select useful text and copy it manually before dismissing. There is no automatic link opening, clipboard write, calendar access, text storage or OCR during folder scans. As with any manual copy, system clipboard settings apply. OCR and locale-based detection can miss or misread small text, line breaks, dates and URLs. Verify against the image. No finding affects keeper or staging decisions.

### Stage and confirm

Use a checkbox or Shift-Command-X on a preview to stage one file. The Selected filter shows staged files matching the search. Filtering preserves staging. **Review Staged** includes every checked path even if filtered out. Inspect group keepers, remove individual entries or return to Compare or text rescue. Reopen Review Staged after inspecting. Continue is blocked for empty or unprotected batches. It freezes the paths and keeper choices for a separate confirmation with count and total logical bytes. Cancel leaves files untouched. Only **Move to Trash** starts moving confirmed items. Staged size is not guaranteed savings. Hard links and shared storage can overstate it, and Trash still occupies space.

Check the per-file results. Failed items can be stale, so rescan before retrying. To restore a moved file, open Trash in Finder, select it and choose File → Put Back. If unavailable, drag it from Trash to a safe folder without replacing anything. Do not empty Trash during testing.

## Implementation and limits

- **ScreenshotTidy.swift** owns the single window, NSOpenPanel, review state, filters, preview and confirmation snapshot. Scanning, preview decoding and Trash operations run off the main actor. No automatic checkmarks, saved folder access, telemetry, networking, account or monitoring. Choose a local, unsynced folder to avoid any independent cloud provider activity. This local development target does not enable App Sandbox.
- **Comparison.swift** supplies the linked panes, keeper and staging controls, text rescue and folder configuration sheets.
- **Backlog.swift** merges explicitly included sources, runs optional Vision OCR and freezes the confirmed batch. For each grouped candidate, it revalidates a keeper for every applicable group immediately before the candidate's own checks. Missing or changed keepers block affected moves unless another verified keeper covers that group. Concurrent changes after a check remain possible.
- **Library.swift** uses Foundation and Darwin to inspect the folder and regular files, open with O_NOFOLLOW, compare descriptor metadata and read bounded data. CryptoKit SHA-256 hashes the complete bytes. ImageIO creates oriented thumbnails and separate larger previews. Before each move it compares the direct parent, folder device and inode, file device and inode, size, modification and change times, and digest. It checks the folder and file again immediately before calling FileManager.trashItem. No deletion fallback or overwrite operation exists. Each move has an independent result. Like other path-based APIs, Trash cannot atomically combine validation with moving. A concurrent replacement in the final interval remains possible. Use a stable folder under your control. Hard-linked siblings can change metadata after a move and be conservatively skipped.
- **Grouping.swift** orders by full path with digest and hash tie breakers. Equal SHA-256 digests form exact groups. For similarity, a 240-pixel maximum thumbnail is resampled to 9 × 8 grayscale. Each horizontal pair contributes one bit based on whether the left pixel is brighter. A file joins the first representative within five differing bits out of 64, otherwise it starts a cluster. Only clusters containing different digests get Similar labels. An exact pair can also belong to a larger similar group. Numbers are local to the current review.
- Similarity is a suggestion. Flat backgrounds, repeated layouts, color changes or small text edits can produce false positives. Crops, shifts and scaling can hide matches. Matching is greedy and nontransitive. Renaming can change the representative. Comparison can take quadratic time, and thumbnails stay in memory. This MVP is meant for modest folders.
- **LibraryTests.swift** covers discovery, corrupt data, exact copies, selection reset, path boundaries, changed, missing and replaced files, links partial failures, same-name cross-folder selection, exclusions, missing keepers, overlapping groups and detector output on synthetic text. **GroupingTests.swift** covers ordering, threshold boundaries, greediness and overlapping labels.

## Mac acceptance checklist

Use disposable images made from a blank drawing, shapes and text. Save a PNG under a matching name, make a byte copy with another matching name and export the same drawing as JPEG and HEIC if supported. Include an unrelated drawing, a small edit, an arbitrary filename, an invalid PNG containing text, a hidden file, a nested folder and a symlink to another fixture.

- [ ] Cancel the picker, choose an empty folder and try a folder with only corrupt files. Verify distinct empty, skipped and permission error states. Exercise denied access where already restricted. Do not grant Full Disk Access.
- [ ] Verify default discovery, explicit wider scope, format support, no nested files or link targets, and selection reset on scope change and rescan. Check loading feedback with many copies.
- [ ] Compare exact copies against re-exports and unrelated images. Check stable grouping on rescan, sorting, filename search, full paths, thumbnails, sizes, dates and larger previews. Change a fixture's modification date and test the age boundary.
- [ ] Inspect light and dark appearance, increased contrast, focus rings, VoiceOver labels, keyboard navigation, resizing, long paths and narrow layouts. Verify arrow navigation never checks files. Test ⇧⌘X, Tab, Space, ⌘O, ⌘R and Escape. Verify Return alone cannot confirm a destructive move.
- [ ] Check two items, filter one out and verify the confirmation lists both with the correct total. Cancel and verify both are intact. Confirm a single fixture and verify only it enters Finder Trash.
- [ ] Between scan and confirmation edit, rename, remove or replace a fixture with a link. Try replacing the folder as well. Verify refusal and no effect on replacement files or targets.
- [ ] Confirm a mixed batch containing one unchanged and one missing fixture. Check separate results and cleared checks. If a volume without Trash support is available, verify an API failure leaves the original file intact.
- [ ] Restore the moved fixture using Put Back, verify its original location and contents, then rescan.

### Additional acceptance checks

- [ ] Pick two disposable folders with equal filenames, a cross-folder exact pair and visually related variants. Add a folder twice. Verify no repeated entries, correct source paths, counts and staged sizes. Exclude a folder and a filename substring. Ensure excluded files never appear or influence grouping. Confirm that a denied folder leaves accessible ones usable.
- [ ] Compare a pair and a three-member group. Switch peers and Exact/Similar labels. Try portrait beside landscape. Check linked zoom, drag from both sides, keyboard sliders, Reset, long paths, VoiceOver labels, focus order and contrast in light/dark modes.
- [ ] Verify no automatic staging or keeper. Stage then protect the same file. Check it unstages and stays disabled. Release it and verify it remains unchecked. Try overlapping groups and multiple keepers. Confirm an uncovered group prevents Continue.
- [ ] Stage across folders, hide entries with filters and inspect every path. Remove one entry. Cancel the final alert with Escape and check Return cannot move anything. Rescan and verify all staging and keepers clear.
- [ ] While the final alert is open, rename or replace the only keeper. Confirm on synthetic fixtures only. Verify affected candidates stay put, unrelated confirmed files can succeed, reports identify full paths and Finder Put Back restores to the correct folders.
- [ ] Draw a synthetic image containing https://example.org/notes and 2031-09-23. With networking disconnected, explicitly run Find Links & Dates, compare to the source, select and copy text, and verify no browser opens. Repeat with blank, tiny and unclear text, and a modified file. Verify no OCR runs on scan, no automatic clipboard changes and no staging changes.

## GitHub Actions and verification

The [macOS workflow](https://github.com/priyanshuthakare/screenshot-tidy/actions/workflows/macos.yml) runs on branch pushes or manual dispatch. It builds a universal Release app for Apple silicon and Intel, runs Debug XCTest with synthetic fixtures and a simulated Trash mover, then verifies the architectures and ad hoc signature. Only successful runs package the app. The workflow uses read-only repository permissions and no developer credentials.

Open a successful run and download **ScreenshotTidy-macOS** under Artifacts within 14 days. Extract the artifact and then ScreenshotTidy.zip to obtain ScreenshotTidy.app. This is an ad hoc signed development build without notarization. If macOS blocks it, build from source in Xcode using the steps above.

CI does not verify actual UI appearance, keyboard navigation, accessibility, live OCR quality, folder permission prompts or Finder Trash and restoration. Complete the manual checklist using disposable fixtures on a Mac.
