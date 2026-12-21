# How staging and unstaging selected lines work

Select one continuous range in either pane of the **Git Diff** tab. Use the
toolbar button or right-click the selection. The file list that opened the
preview determines which action runs:

| Preview | Action | Current contents | Replacement source |
| --- | --- | --- | --- |
| Changed Files | Stage Selected Lines | Index | Working file or unsaved editor buffer |
| Staged Files | Unstage Selected Lines | Index | HEAD |

Both actions build a **forward patch against the current index** and send
it to `git apply --cached`. Neither action saves the editor, writes the
working file, or changes HEAD.

This walkthrough starts with an open preview. See [How the Git diff preview
works](diff_preview.md) for how LazGit retrieves the file versions, aligns
the rows, and records the comparison snapshot.

## Example: stage one change in a partially staged file

Suppose `example.pas` contains the following lines, represented by short
labels. `B-staged` is already staged. The working file introduces `X` and
edits both `C` and `D`.

| HEAD | Index before | Working file |
| --- | --- | --- |
| A | A | X |
| B | B-staged | A |
| C | C | B-staged |
| D | D | C-edited |
| E | E | D-edited |
| | | E |

Select working line 4, `C-edited`, and click **Stage Selected Lines**.
The expected index is:

```text
A
B-staged
C-edited
D
E
```

The important detail is that working line 4 replaces **index line 3**.
Using the same line number on both sides would replace `D` instead of `C`.

## 1. SynEdit reports a selection

The two `TSynEdit` controls in [uDiffPreview.lfm](../source_editor/uDiffPreview.lfm)
share a toolbar and popup menu. In
[uDiffPreview.pas](../source_editor/uDiffPreview.pas), `Scroll` receives
SynEdit status changes. When `scSelection` is present, it calls
`UpdateLineAction` with the editor that raised the event.

`FocusChanged` updates the active pane when focus moves. Before the
context menu opens, `PrepareMenu` uses `DiffMenu.PopupComponent` to identify
the pane that received the right-click.

`UpdateLineAction` remembers that editor in `FSelection` and enables both
controls from the same check:

```pascal
FSelection := Edit;
LinesButton.Enabled := SelectedRows(First, Last);
DiffMenuSelectedLines.Enabled := LinesButton.Enabled;
```

The pane determines **which rows** the user selected. It does not determine
the direction of the operation. Selecting a deleted line in the left pane
of an unstaged preview still stages that deletion.

## 2. `SelectedRows` converts the selection into display rows

SynEdit uses one-based positions. The comparison stores zero-based rows.
`SelectedRows` converts the endpoints into an inclusive interval:

```pascal
First := FSelection.BlockBegin.Y - 1;
Last := FSelection.BlockEnd.Y - 1;
if (FSelection.BlockEnd.X = 1) and (FSelection.BlockEnd.Y > FSelection.BlockBegin.Y) then
  Dec(Last);
Last := Min(Last, High(Rows));
```

Selecting part of a line selects the whole logical row. A selection ending
at column one of the following line excludes that following line. For
example, selecting from `(1, 4)` to `(1, 5)` gives `First = Last = 3`.

The action requires:

- A bound file list and no pending write from this preview.
- One nonempty selection in normal selection mode.
- At least one changed row inside the selected interval.
- A file eligible for the requested operation.

`LineStagingError` in [uLineIndex.pas](../source_editor/uLineIndex.pas)
rejects selected-line staging for untracked and intent-to-add files.
These files still support preview and whole-file staging. An already
staged addition can be partially unstaged.

## 3. The button and menu both call `ApplyLines`

`TLazGitDiffPreview.ApplyLines` checks the selection again, copies the
original request, and calls `ReadEditorBuffer` on the UI thread.

For staging, it compares three values with the preview request:

| Value | What it detects |
| --- | --- |
| `HasBuffer` | Whether the editor now has unsaved changes |
| `Revision` | Whether SynEdit's `ChangeStamp` changed |
| `Buffer` | Whether the captured unsaved text changed |

If any value differs, LazGit refreshes the preview and asks the user to
review it. No index worker starts. Unstaging skips this editor check because
its replacement text comes from HEAD.

Otherwise, `ApplyLines` creates a worker with the cached comparison and
the selected display rows:

```pascal
Worker := TLineIndexWorker.Create(FRequest, FSnapshot, First, Last);
```

## 4. The repository accepts or rejects the write

`ApplyLines` submits the worker through `FSource.StartIndex(Worker)`.
The call passes through two frames:

1. `TLazGitFileList.StartIndex` in [uFileList.pas](../form/frame/uFileList.pas)
   calls the file list's `FOnIndex` callback.
2. `TLazGitProjectFrame.StartIndex` in [uProject.pas](../form/frame/uProject.pas)
   checks that the repository is bound and no other index worker is active.

Whole-file and selected-line actions use the same repository-level check.
If the repository is busy, the file list frees the rejected worker and
the preview reports that an update is already in progress.

If accepted, the project frame owns the worker, disables both file lists,
starts the thread, and enables its completion timer. The preview stores
the worker in `FWriting` and disables its line action. Closing the preview
does not cancel an accepted write.

## 5. The background worker starts

The worker inherits the shared Git process and status-refresh logic:

```text
TThread
└── TGitWorker
    └── TStatusWorker
        └── TIndexWorker
            └── TLineIndexWorker
```

`TGitWorker.Execute` in [uWorker.pas](../core/uWorker.pas) prepares the
thread, locates Git, and calls `Lookup`. `TIndexWorker.Lookup` in
[uStatus.pas](../core/uStatus.pas) calls the overridden
`TLineIndexWorker.WriteIndex`.

`WriteIndex` rechecks file eligibility and selection bounds. It also
determines whether unstaging a staged deletion must recreate the index
entry. The remaining steps through the status refresh run on this thread.

## 6. `CheckConversions` checks Git's text rules

LazGit rejects ambiguous line endings recorded by the comparison worker.
For staging an existing working file, it then runs:

```bash
git check-attr -z filter working-tree-encoding ident text eol crlf -- example.pas
```

Git returns NUL-separated records. Each contains the path, attribute name,
and value. For example, `\0` below represents a NUL byte:

```text
example.pas\0filter\0unspecified\0
example.pas\0working-tree-encoding\0unspecified\0
example.pas\0ident\0unspecified\0
example.pas\0text\0set\0
example.pas\0eol\0crlf\0
example.pas\0crlf\0unspecified\0
```

The worker rejects active filters, working-tree encodings, and `ident`
expansion. It uses `text` and `eol` to determine normalization and consults
the legacy `crlf` attribute only when `text` is unspecified.

An empty index blob has no line endings to inspect. If the attributes
leave normalization undecided, LazGit asks Git for its configuration:

```bash
git config --type=bool-or-str --default=false --get core.autocrlf
```

Git normalizes boolean aliases such as `off`, `no`, and `0` to `false`.
The worker can then choose whether to preserve CRLF or stage LF.

Unstaging uses the original HEAD bytes. Staging a deletion supplies no
working-file text. Neither case needs a working-tree attribute lookup.

## 7. `SelectedLines` maps display rows to the index

`MakePatch` calls `SelectedLines(FStart, FStop)`. The comparison snapshot
contains three arrays:

| Array | Contents |
| --- | --- |
| `Base` | Exact index lines, including original line endings |
| `Other` | Exact working or unsaved lines for staging, HEAD lines for unstaging |
| `Rows` | Aligned display rows with source line numbers and index offsets |

For the example, the unstaged preview has this alignment:

| Display row | Index | Working file | `IndexStart` | Changed |
| ---: | --- | --- | ---: | --- |
| 1 | | X | 0 | Yes |
| 2 | A | A | 0 | No |
| 3 | B-staged | B-staged | 1 | No |
| **4** | **C** | **C-edited** | **2** | **Yes** |
| 5 | D | D-edited | 3 | Yes |
| 6 | E | E | 4 | No |

`IndexStart` counts index lines preceding a display row. An insertion has
no index line, so `X` and `A` both start at index offset zero.

The worker trims unchanged rows from both ends of the selection. It uses
the first selected row's `IndexStart` as the start offset. The next row
after the selection supplies the exclusive stop offset, or the end of the
index if the selection reaches the last display row.

```pascal
First := FSnapshot.Rows[FFirst].IndexStart;
if FLast = High(FSnapshot.Rows) then Stop := Length(FSnapshot.Base)
else Stop := FSnapshot.Rows[FLast + 1].IndexStart;
```

For display row 4, the index interval is `[2, 3)`. It contains only `C`.
The replacement array `FTarget` contains only `C-edited`.

### How the worker chooses replacement text

For staging, the worker reads `Row.NewNumber`. For unstaging, it reads
`Row.OldNumber`. A zero line number represents a gap on that side.

| Selected row | Result |
| --- | --- |
| Replacement | Replace the corresponding index line with the other side's line |
| Insertion into the index | Insert the other side's line at the index gap |
| Deletion from the index | Consume the index line and emit no replacement |
| Unchanged row between edits | Copy the exact index bytes |

This also handles unequal replacements. If `B, C, D` becomes `X, Y`,
selecting only the first aligned row replaces `B` with `X`. It leaves
`C` and `D` in the index.

Changed working lines use the chosen index line ending. If an insertion
follows an unterminated final line, the worker includes that preceding
line in the replacement so it can add the necessary separator. It also
prevents an unterminated replacement from joining an unselected suffix.

## 8. `MakePatch` constructs one unified patch

`BuildHunk` adds up to three context lines on each side of the selected
index interval. **Context comes from the index**, so nearby working edits
do not enter the patch accidentally.

For the example, the generated patch is:

```diff
diff --git "a/example.pas" "b/example.pas"
--- "a/example.pas"
+++ "b/example.pas"
@@ -1,5 +1,5 @@
 A
 B-staged
-C
+C-edited
 D
 E
```

`X` is absent. The patch uses `B-staged` and `D` as context because those
are the current index contents. Neither `B` from HEAD nor `D-edited` from
the working file belongs in this patch.

Three helpers handle the patch format:

- `QuotedPath` quotes paths and escapes quotes, backslashes, tabs, and line breaks.
- `HunkRange` converts offsets and counts to unified diff coordinates.
  Empty ranges point to the line before the insertion.
- `WriteRange` writes context, removed lines, and added lines with their
  prefixes. It emits `\ No newline at end of file` when required.

For an existing file, the patch preserves the index mode. Restoring a
staged deletion uses the HEAD mode and a `new file mode` header. Removing
all lines of a staged addition during unstaging, or staging an entire file
deletion, uses `deleted file mode`. The absent side is `/dev/null`.
Replacing the contents of an ordinary tracked file with empty text keeps
the index entry.

The worker builds the patch in memory from cached rows. It does not run
a second `git diff` or create a temporary patch file.

## 9. `CheckSource` verifies the replacement source

After building the patch, the worker checks that the source still matches
the preview.

**Staging:** `TGitFilePlatform.ReadSnapshot` rereads the working file and
compares its bytes with `FSnapshot.Disk`. For an unsaved buffer, this disk
check complements the earlier UI-thread editor check. For a deletion,
the file must still be absent.

**Unstaging:** the worker asks Git for the current HEAD entry:

```bash
git cat-file -z '--batch-check=%(objectmode) %(objectname) %(objecttype)'
```

It sends the cached `HeadSpec`, such as `HEAD:example.pas`, followed by a
NUL byte. Git returns the mode, object ID, and type, or a `missing` record.
The response must match `FSnapshot.HeadEntry`. A rename uses the original
HEAD path. A staged addition must still be absent from HEAD, including
before the repository's first commit.

## 10. `CheckIndex` verifies the patch base

`IndexBlobID` reads the current entry using a literal repository-relative
path:

```bash
git --literal-pathspecs ls-files --stage -z -- example.pas
```

A present entry looks like this, with an abbreviated ID:

```text
100644 78ad32... 0\texample.pas\0
```

The fields are the mode, blob ID, stage number, and path. `\t` represents
a tab. LazGit requires exactly one stage-zero record for a present file.
It accepts regular files with mode `100644` or `100755` and compares the
ID against the preview. Restoring a staged deletion requires an absent
index entry.

An empty tracked file can share its blob ID with an intent-to-add entry.
When staging against an empty base, LazGit also runs:

```bash
git --literal-pathspecs diff-files --name-only -z --diff-filter=A -- example.pas
```

A reported addition causes the worker to reject selected-line staging.

If a freshness check fails, LazGit stops before applying the patch.
These checks narrow the window for external changes but do not lock the
repository between validation and `git apply`.

## 11. Git applies the patch to the index

`WriteIndex` sends the patch on stdin:

```pascal
Result := RunGit(FRoot, ['apply', '--cached', '--whitespace=nowarn'], Patch, Output);
```

The equivalent command is:

```bash
git apply --cached --whitespace=nowarn
```

`--cached` applies the patch only to the index. `--whitespace=nowarn`
suppresses whitespace warnings without asking Git to rewrite whitespace.
Git checks the patch context as it applies the change.

For **Unstage Selected Lines**, `SelectedLines` already chose replacement
bytes from HEAD. The patch therefore transforms the index in the desired
direction without `--reverse`.

After staging the example, the index contains `B-staged` and `C-edited`.
The working file still contains `X` and `D-edited`. An unsaved source
buffer remains unsaved.

## 12. `VerifyWrite` checks the result

After a successful apply, `VerifyWrite` calls `IndexBlobID` again. A
removed entry must be absent. Otherwise, the entry must have the expected
mode and stage, and the worker reads its new contents:

```bash
git cat-file blob <new-blob-id>
```

The nested `Match` procedure compares the returned bytes against three
segments, in order:

| Segment | Source | Example |
| --- | --- | --- |
| Unchanged prefix | `Base[0 .. FStart)` | `A`, `B-staged` |
| Replacement | `FTarget` | `C-edited` |
| Unchanged suffix | `Base[FStop .. end)` | `D`, `E` |

It checks the final byte count too. This verifies the entire blob without
constructing a second complete expected file.

If verification fails after Git accepted the patch, LazGit records a
verification error and keeps `IndexUpdated` true. The user sees that the
write succeeded but verification failed, rather than an invitation to
apply the same patch again.

## 13. The worker refreshes repository status

`TIndexWorker.Lookup` normally runs `TStatusWorker.Lookup` after the write
attempt, including after a rejected or failed write:

```bash
git --no-optional-locks status --porcelain=v1 -z --untracked-files=all
```

The parser reads the index and working-tree status codes and NUL-delimited
paths into `TFileStatus` records. The example is still modified on both
sides, so the file appears under both **Staged Files** and **Changed Files**.

The worker tracks the write outcome separately from the status refresh.
If Lazarus shuts down during an accepted write, the project waits for the
write to finish. The subsequent status read can be skipped or cancelled.

## 14. The UI updates both lists and the preview

The project completion timer calls `TLazGitProjectFrame.CheckStatus`. It
discards any older status read, waits for the index worker to finish, and
re-enables the file lists. When refreshed status is available, it calls:

```pascal
StagedFiles.UpdateFiles(FStatusWorker.Files);
ChangedFiles.UpdateFiles(FStatusWorker.Files);
```

`DiffIndexFinished` checks that the Git Diff tab still exists and that
its `FWriting` refers to this worker. A completed write cannot replace
a different preview that the user opened in the meantime.

For the matching preview, it rereads the editor state, finds the refreshed
file status, and calls `View.Preview(Request, False)` when a comparison
is still applicable. This starts a new [diff preview](diff_preview.md).
`Preview` saves the caret, selection, and scroll positions in both panes.
`Display` restores them after loading the new rows.

The remaining unstaged changes in the example are:

```diff
+X
 A
 B-staged
 C-edited
-D
+D-edited
 E
```

If no applicable changes remain, the preview reports **No text changes**.
If status could not be read, it prompts the user to refresh Changes.

## Execution path at a glance

```text
UI thread
  Scroll / FocusChanged / PrepareMenu
    UpdateLineAction
      SelectedRows
  Toolbar or context menu
    ApplyLines
      SelectedRows
      ReadEditorBuffer
      TLineIndexWorker.Create
      TLazGitFileList.StartIndex
        TLazGitProjectFrame.StartIndex
          Start worker and enable completion timer

Background thread
  TGitWorker.Execute
    TIndexWorker.Lookup
      TLineIndexWorker.WriteIndex
        CheckConversions                 git check-attr, git config if needed
        MakePatch
          SelectedLines
          QuotedPath
          BuildHunk
            HunkRange / WriteRange
        CheckSource                      ReadSnapshot or git cat-file
        CheckIndex
          IndexBlobID                    git ls-files --stage
          Check empty base if needed     git diff-files
        RunGit                           git apply --cached
        VerifyWrite
          IndexBlobID                    git ls-files --stage
          Match                          compare git cat-file blob output
      TStatusWorker.Lookup               git status

UI thread
  TLazGitProjectFrame.CheckStatus
    StagedFiles.UpdateFiles
    ChangedFiles.UpdateFiles
    DiffIndexFinished
      ReadEditorBuffer
      Preview or ClearPreview
    Release worker and report any error
```

## Cost of a selected-line update

For a normal modification, staging and unstaging each use six Git commands
from submission through status refresh. Staging starts with `check-attr`;
unstaging starts with `cat-file --batch-check`. Both then read the index,
apply the patch, reread the index, read the resulting blob, and refresh
status. Empty files, deletions, and failed checks can change this count.
Opening and refreshing the diff are separate comparisons.

Let `N` be the file size, `S` the selected text across both sides, and
`C` the surrounding context size.

| Operation | Time |
| --- | --- |
| Map selection and build patch | O(S + C) |
| Validate working-file bytes when staging | O(N) |
| Verify resulting blob | O(N) |
| Overall file processing | O(N) |

Patch construction uses O(S + C) additional space. Reading the disk
snapshot or verifying the full blob brings peak additional space to O(N).
These estimates exclude Git internals, repository-wide status work, and
the separate preview comparisons. A single continuous selection needs no
range sorting or merging.

## Source map

| File | Responsibility |
| --- | --- |
| [uDiffPreview.lfm](../source_editor/uDiffPreview.lfm) | Toolbar and context menu bindings |
| [uDiffPreview.pas](../source_editor/uDiffPreview.pas) | Selection, editor freshness, action dispatch, and preview restoration |
| [uComparison.pas](../source_editor/uComparison.pas) | Cached raw lines, aligned rows, and snapshot metadata |
| [uLineIndex.pas](../source_editor/uLineIndex.pas) | Conversion checks, row mapping, patch construction, validation, apply, and verification |
| [uFileList.pas](../form/frame/uFileList.pas) | Forward the worker to the owning repository |
| [uProject.pas](../form/frame/uProject.pas) | Serialize repository writes and handle completion |
| [uStatus.pas](../core/uStatus.pas) | Track write and refresh outcomes, parse repository status |
| [uWorker.pas](../core/uWorker.pas) | Execute Git and handle stdin, stdout, stderr, limits, and cancellation |
| [uLinux.pas](../integration/uLinux.pas) | Read working files and check for missing paths on Linux |
| [tests/lines.pas](../tests/lines.pas) and [tests/lines.sh](../tests/lines.sh) | Exercise selected-line operations in isolated Git repositories |
