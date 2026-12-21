# How the Git diff preview works

Clicking a file row opens a read-only **Git Diff** tab. The Lazarus UI thread
captures the request, a background worker compares the two file versions, and
the UI thread renders the result in two synchronized SynEdit panes.

The selected list determines what the panes show:

| List | Left pane | Right pane |
| --- | --- | --- |
| Changed Files | Index | Working tree |
| Changed Files, with unsaved edits | Index | Working tree (unsaved) |
| Staged Files | HEAD | Index |

The **index** is the version staged for the next commit. **HEAD** is the
currently checked-out commit. A partially staged file can appear in both
lists, with a different comparison in each.

## 1. A file row receives the click

Both staged and unstaged rows inherit from `TLazGitFileRow`. Clicking the
filename invokes `RowClick` in [uFileRow.pas](../form/frame/uFileRow.pas):

```pascal
procedure TLazGitFileRow.RowClick(Sender: TObject);
begin
  if FHeading then Exit;
  Selected := not Selected;
  if Assigned(FOnSelection) then FOnSelection(Self);
end;
```

The row ignores heading clicks, toggles its selection, and notifies its
parent file list. Other selected rows keep their selection.

## 2. The file list dispatches the request

When [uFileList.pas](../form/frame/uFileList.pas) creates a row, it assigns:

```pascal
Result.OnSelection := @RowSelected;
```

`TLazGitFileList.RowSelected` receives the clicked row and calls:

```pascal
PreviewFile(Self, FRoot, Row.FileStatus, FStaged, Row.Selected);
```

For example, clicking `src/example.pas` under **Changed Files** might pass:

| Argument | Example |
| --- | --- |
| `Self` | Changed Files frame |
| `FRoot` | `/home/alex/project` |
| `Row.FileStatus.Path` | `src/example.pas` |
| `Row.FileStatus.IndexCode` | `M` |
| `Row.FileStatus.WorkTreeCode` | `M` |
| `FStaged` | `False` |
| `Row.Selected` | `True` |

The row already holds the repository-relative path and both status codes.
Opening the preview does not require another `git status`.

## 3. LazGit captures the editor state

`PreviewFile` in [uDiffPreview.pas](../source_editor/uDiffPreview.pas) first
calls `FindTab`. It searches Lazarus source editors for an owned
`TLazGitDiffPreview` component. This identifies the tab independently of its
caption or a user's filename.

If the user deselected the displayed row, LazGit dismisses the tab. It
matches the repository root, file path, and staged side before closing it.
Deselecting another row leaves the current preview open.

For a selected row, `PreviewFile` builds a request:

```pascal
Request := Default(TComparisonRequest);
Request.Root := Root;
Request.Item := Item;
Request.Staged := Staged;
ReadEditorBuffer(Request);
```

The request type lives in [uComparison.pas](../source_editor/uComparison.pas):

```pascal
TComparisonRequest = record
  Root, Buffer: string;
  Item: TFileStatus;
  Staged, HasBuffer: Boolean;
  Revision: Int64;
end;
```

For an unstaged preview, `ReadEditorBuffer` looks up the source editor by
its full path:

```pascal
Editor := SourceEditorManagerIntf.SourceEditorIntfWithFilename(
  IncludeTrailingPathDelimiter(Request.Root) + Request.Item.Path);
```

If the editor is modified, LazGit copies `Editor.SourceText` into
`Request.Buffer` and sets `HasBuffer`. It also captures SynEdit's
`ChangeStamp` when available. The worker can then compare unsaved text
without accessing UI controls or saving the file. The revision helps detect
a stale preview if the user later stages selected lines.

Staged previews skip the editor lookup because both versions come from Git.

## 4. LazGit creates or reuses the Git Diff tab

`ActivateTab` calls `CreateTab` if `FindTab` found no existing preview.
`CreateTab` asks Lazarus for a unique relative name based on `Git Diff`,
then opens an empty virtual text buffer:

```pascal
LazarusIDE.DoNewEditorFile(Descriptor, TabName, '',
  [nfIsNotPartOfProject, nfOpenInEditor]);
```

LazGit marks the editor read-only and clears the modified flags that
Lazarus sets on a new buffer. The tab creates no physical file and is not
part of the project. It can be closed like a normal editor tab.

`ActivateTab` activates the editor, creates the preview frame if needed,
and attaches it to the editor window:

```pascal
if View = nil then View := TLazGitDiffPreview.Create(Editor.EditorControl);
Window.AddControlToEditor(Editor, View, alClient);
```

The frame, defined in [uDiffPreview.lfm](../source_editor/uDiffPreview.lfm),
holds the actual diff text. Its two read-only `TSynEdit` controls share a
movable vertical splitter.

```text
Git Diff
┌───────────────────────────────────────────────────────┐
│ File path       Previous   Next   Stage Selected Lines│
├───────────────────────────┬───────────────────────────┤
│ Index                     │ Working tree              │
├───────────────────────────┼───────────────────────────┤
│ OldEdit                   │ NewEdit                   │
│                           │                           │
└───────────────────────────┴───────────────────────────┘
                            Splitter
```

## 5. The preview prepares the UI

`PreviewFile` calls:

```pascal
View.BindSource(Source);
View.Preview(Request, True);
```

`BindSource` remembers which file list initiated the preview. Selected-line
actions later use that list to submit an index update for the repository.

`Preview` stores the request, clears the previous comparison, sets the pane
titles, and displays `Loading diff: src/example.pas`. It sets the toolbar
and context menu action to **Stage Selected Lines** or **Unstage Selected
Lines**. Untracked and intent-to-add files still have previews, but their
selected-line staging action is disabled.

If another comparison is still running, `Preview` requests cancellation:

```pascal
if Assigned(FWorker) then
begin
  FWorker.Terminate;
  FPending := True;
end
else Start;
```

Each new click replaces the stored request. Once the old worker finishes,
LazGit discards its cancelled result and starts the latest request.

## 6. The comparison starts on a background thread

`TLazGitDiffPreview.Start` creates the worker and enables the completion
timer:

```pascal
procedure TLazGitDiffPreview.Start;
begin
  FPending := False;
  FWorker := TComparisonWorker.Create(FRequest);
  FWorker.Start;
  Completion.Enabled := True;
end;
```

The timer checks for completion every 25 ms while a worker is active.
It does not run Git commands or poll repository status.

`TComparisonWorker` inherits from `TGitWorker`, which inherits from
`TThread`. Starting the thread invokes `TGitWorker.Execute` in
[uWorker.pas](../core/uWorker.pas):

```pascal
procedure TGitWorker.Execute;
begin
  TGitProcessPlatform.PrepareThread;
  FExecutable := TGitProcessPlatform.FindGit;
  Lookup;
end;
```

`Lookup` is virtual. For this worker, execution continues in
`TComparisonWorker.Lookup` in [uComparison.pas](../source_editor/uComparison.pas).

## 7. The worker retrieves both file versions

`Lookup` begins with `GetContents(Before, After)`. The status code for the
selected side determines which versions exist.

| File status | `Before` | `After` |
| --- | --- | --- |
| Unstaged modification | Index | Working file or unsaved buffer |
| Staged modification | HEAD | Index |
| Untracked file | Empty | Working file or unsaved buffer |
| Staged addition | Empty | Index |
| Unstaged deletion | Index | Empty |
| Staged deletion | HEAD | Empty |
| Staged rename | HEAD at original path | Index at destination path |

An unresolved conflict has no single usable index version. LazGit reports
the conflict instead of choosing a side.

### Reading the index

For an ordinary unstaged modification, `GetContents` calls:

```pascal
Before := Blob(':0:' + Path, FSnapshot.IndexMode, FSnapshot.IndexID);
```

`Blob` runs:

```bash
git cat-file -z \
  '--batch=%(objectmode) %(objectname) %(objecttype) %(objectsize)'
```

It sends this request on stdin, where `\0` represents a NUL byte:

```text
:0:src/example.pas\0
```

`:0:` selects the stage-zero index entry. NUL termination allows paths
containing newlines. The response consists of a header, the exact blob
bytes, and a final newline added by Git. For example, with the object ID
abbreviated here for readability:

```text
100644 78ad32... blob 26
begin
  Count := 10;
end.
```

`Blob` parses the file mode, object ID, object type, and byte count. It
checks that the response contains exactly the reported number of content
bytes plus Git's delimiter. This preserves a missing final newline in the
original file. The mode and object ID stay in the snapshot for later
index validation.

### Reading the working file

For a present working file, `GetContents` calls:

```pascal
FSnapshot.Disk := TGitFilePlatform.ReadSnapshot(
  IncludeTrailingPathDelimiter(FRequest.Root) + Item.Path, MaxGitOutputBytes);
```

On Linux, `TLinuxGitFiles.ReadSnapshot` in
[uLinux.pas](../integration/uLinux.pas) opens the file, checks its type and
size, and reads its bytes. If the request contains unsaved text, the worker
uses that text for `After` and retains the disk snapshot for freshness
checks. It restores a UTF-8 BOM if the file has one and Lazarus omitted it
from `SourceText`.

### Reading HEAD

For a staged modification, `GetContents` calls `Blob` twice, with these
requests:

```text
HEAD:src/example.pas\0
:0:src/example.pas\0
```

The first supplies `Before`, the second supplies `After`. A staged rename
or copy uses the original path for HEAD. The snapshot retains the HEAD
lookup and expected entry so unstaging can detect a change to HEAD.

## 8. How the worker communicates with Git

Both `Blob` and the later diff command use `TGitWorker.RunGit` in
[uWorker.pas](../core/uWorker.pas). It creates a `TProcess`, sets the
repository as its working directory, and passes arguments individually:

```pascal
Git.Executable := FExecutable;
Git.CurrentDirectory := Dir;
Git.Options := [poUsePipes];
Git.Parameters.AddStrings(Args);
TGitProcessPlatform.Start(Git);
```

`ExchangeData` feeds stdin while draining stdout and stderr separately.
This prevents a large input or output from blocking the other pipes.
Keeping diagnostics separate also prevents warnings from corrupting a
blob or diff response.

Each command has a 15-second timeout and a combined 16 MiB stdout/stderr
limit. `RunGit` checks the expected exit code and returns stdout on
success or diagnostics on failure. The platform adapter handles process
startup and cleanup, including cancellation.

## 9. The worker prepares display text and exact bytes

`Lookup` checks for mixed or unsupported line endings and records the
line-ending convention. `LoadLines` rejects NUL-containing binary data,
checks the byte limit, normalizes line endings to LF, and rejects previews
with 50,000 or more LF characters.

It keeps two representations of the input:

| Representation | Purpose |
| --- | --- |
| `FOld`, `FNew` | Normalized lines for comparison and display |
| `FSnapshot.Base`, `FSnapshot.Other` | Exact lines, including original endings, for selected-line patches |

`Base` always represents the index. For staging, `Other` represents the
working file or editor buffer. For unstaging, `Other` represents HEAD.
This distinction matters because the index appears on opposite sides of
the two previews.

## 10. Git computes line and character differences

If the normalized texts are identical, the worker aligns unchanged rows
directly. If either side is empty, it creates the added or deleted rows
directly. Neither case needs a Git diff process.

Otherwise, `TGitWorker.DiffText` writes `Before` to a private temporary
file and sends `After` through stdin. The command is equivalent to:

```bash
git diff \
  --no-index \
  --no-color \
  --no-ext-diff \
  --no-textconv \
  --text \
  --unified=0 \
  --inter-hunk-context=0 \
  --word-diff=porcelain \
  --word-diff-regex=. \
  -- /tmp/lazgit-XXXXXX -
```

| Argument | Purpose |
| --- | --- |
| `--no-index` | Compare the two supplied inputs directly |
| `--no-color` | Avoid terminal color sequences |
| `--no-ext-diff`, `--no-textconv` | Disable external diff tools and text conversions |
| `--text` | Treat both inputs as text |
| `--unified=0` | Omit unchanged context lines |
| `--inter-hunk-context=0` | Keep changes separated by unchanged lines in separate hunks |
| `--word-diff=porcelain` | Emit machine-readable runs of changed and unchanged text |
| `--word-diff-regex=.` | Treat individual characters as words |
| `-` | Read the second input from stdin |

One Git invocation supplies both line ranges and character changes.
`git diff --no-index` returns exit code `1` when it finds differences, so
`DiffText` expects that code. It removes the temporary file after the
command finishes, including on failure.

## 11. The worker receives Git's porcelain output

Suppose the index contains `Count := 10;` and the editor contains
`Count := 20;`. The relevant output looks like this, with `␠` marking
the trailing space after `:=`:

```text
@@ -1 +1 @@
 Count :=␠
-1
+2
 0;
~
```

The first character of each output line determines how to interpret it:

| Prefix | Meaning |
| --- | --- |
| `@@` | Start of a changed block, or hunk |
| Space | Text common to both inputs |
| `-` | Text removed from the old input |
| `+` | Text added in the new input |
| `~` | Newline in Git's output |

Git identified `1` and `2` as the only differing characters. The worker
receives the complete response in a string called `Patch`.

## 12. `AlignLines` maps hunks to display rows

`TComparisonWorker.AlignLines` reads `Patch` one line at a time. For a
header such as:

```diff
@@ -10,2 +10,3 @@
```

`ReadRange` in [uDiff.pas](../source_editor/uDiff.pas) extracts the start
and count for each side. Here, two old lines starting at line 10 correspond
to three new lines starting at line 10. An omitted count means one line.
A zero count describes a gap after the specified line.

The parser converts the positions to offsets and checks that the unchanged
distance before the hunk agrees on both sides. Git omitted those unchanged
lines, so LazGit adds them from the original inputs:

```pascal
Append(A - FOldPos, B - FNewPos, False);
```

It then initializes a character cursor for each side and appends the
changed rows:

```pascal
Append(OldCount, NewCount, True);
```

`Append` creates `Max(OldCount, NewCount)` display rows. For example, if
`A, B, C, D` becomes `A, X, Y, Z, D`, the resulting mapping is:

| Display row | Old line | Old text | New line | New text | Changed |
| ---: | ---: | --- | ---: | --- | --- |
| 1 | 1 | A | 1 | A | No |
| 2 | 2 | B | 2 | X | Yes |
| 3 | 3 | C | 3 | Y | Yes |
| 4 | 0 | | 4 | Z | Yes |
| 5 | 4 | D | 5 | D | No |

Line number `0` marks an alignment gap. The left pane displays an empty
row beside `Z`, so `D` appears at the same height in both panes.

After the last hunk, `AlignLines` verifies that the remaining line counts
agree and appends the unchanged tail.

## 13. Two cursors track character highlights

`AlignLines` maintains two `TWordCursor` records, one for each input.
`StartHunk` initializes them. `ConsumeRun` checks the bytes in each run
against the original normalized text and advances the appropriate cursor:

| Git output | Left cursor | Right cursor |
| --- | --- | --- |
| Common text | Advance | Advance |
| Removed text | Advance and highlight | Stay |
| Added text | Stay | Advance and highlight |

For `Count := 10;` versus `Count := 20;`, both cursors advance past
`Count := `. The left cursor records `1` as removed, the right cursor
records `2` as added, and both advance past `0;`.

Git's `~` marker does not say which input advanced. `AdvanceLines` uses
each input's actual line lengths, so a matching run can span line breaks.
`AddSpan` expands boundaries to whole UTF-8 characters and merges adjacent
or overlapping spans. `FinishHunk` verifies that both cursors consumed
their expected text.

## 14. The worker stores the comparison model

Each aligned display row is a `TComparisonLine`:

```pascal
TComparisonLine = record
  OldNumber, NewNumber: Integer;
  IndexStart: Integer;
  OldBounds, NewBounds: TChangeBounds;
  Changed: Boolean;
end;
```

| Field | Meaning |
| --- | --- |
| `OldNumber`, `NewNumber` | One-based input line numbers, or zero for a gap |
| `IndexStart` | Number of index lines before this row, including at a gap |
| `OldBounds`, `NewBounds` | Highlight spans as one-based UTF-8 byte columns, with exclusive ends |
| `Changed` | Whether the row belongs to a changed hunk |

The worker stores these records in `FSnapshot.Rows`. The UI can now render
the preview, and [uLineIndex.pas](../source_editor/uLineIndex.pas) can later
build a patch from selected rows without asking Git to compute the diff again.

## 15. The UI thread accepts the result

The frame's `Completion` timer invokes `TLazGitDiffPreview.CheckResult`.
While the worker runs, the handler returns immediately:

```pascal
if not FWorker.Finished then Exit;
```

When the worker finishes, the handler disables the timer and calls
`AcceptWorkerResult`. A successful comparison proceeds to `Display`.
A failed comparison shows its error in the title. A cancelled comparison
is discarded.

The handler frees the worker after processing its result. If the user
selected another file while it was running, `FPending` causes `Start` to
launch the latest request.

## 16. `Display` populates both SynEdit controls

`Display` selects a Lazarus syntax highlighter using the file extension,
then retains the completed snapshot:

```pascal
FSnapshot := FWorker.Snapshot;
```

It wraps updates to both controls in `BeginUpdate` and `EndUpdate` to
avoid repainting after each line. The main loop uses the row mapping:

```pascal
for Row in Rows do
begin
  if Row.OldNumber = 0 then OldEdit.Lines.Add('')
  else OldEdit.Lines.Add(FWorker.OldLines[Row.OldNumber - 1]);
  if Row.NewNumber = 0 then NewEdit.Lines.Add('')
  else NewEdit.Lines.Add(FWorker.NewLines[Row.NewNumber - 1]);
end;
```

Both editors now contain the same number of display rows. Their source
line numbers can still differ.

## 17. SynEdit paints the diff

Three mechanisms in [uDiffPreview.pas](../source_editor/uDiffPreview.pas)
use the same aligned rows:

- **`TDiffMarkup`** paints muted backgrounds across changed lines and
  stronger backgrounds over the character spans in `OldBounds` and
  `NewBounds`. SynEdit requests this markup as it paints visible text.
- **`TDiffNumbers.Paint`** draws the original line numbers and colors the
  line-number gutters. Alignment gaps have no source line number.
- **`UpdateOverviews`** builds removed and added marker arrays using
  display-row positions. It calls `TLazGitGutter.SetOverview` in
  [uGutter.pas](../source_editor/uGutter.pas) for each pane's right-side
  line overview.

## 18. Navigation and scrolling

On a newly opened comparison, `Navigate(NextButton)` finds the first
changed block and scrolls both panes to it. Previous and Next navigate
between block starts. If there are no changes, the title reports
**No text changes** and navigation is disabled.

`Scroll` synchronizes `TopLine` and `LeftChar` between the editors.
`FScrolling` prevents a programmatic scroll in one pane from triggering
another update in the other pane.

When an index update refreshes the current comparison, `Preview` saves
both panes' caret, selection, and scroll positions. `Display` restores
them after populating the new rows.

## Execution path at a glance

```text
UI thread
  TLazGitFileRow.RowClick
    TLazGitFileList.RowSelected
      PreviewFile
        FindTab
        ReadEditorBuffer
        ActivateTab
          CreateTab                         if needed
          TLazGitDiffPreview.Create         if needed
        BindSource
        Preview
          ClearPreview
          Start
            TComparisonWorker.Create
            FWorker.Start
            Enable completion timer

Background thread
  TGitWorker.Execute
    TComparisonWorker.Lookup
      GetContents
        Blob                                git cat-file
        ReadSnapshot / captured editor text
      Check line endings
      LoadLines
      DiffText                              if needed
        WriteGitTempFile
        RunGit                              git diff --no-index
        DeleteFile
      AlignLines
        ReadRange
        Append
        StartHunk
        ConsumeRun
          AdvanceLines
          AddSpan
        FinishHunk

UI thread
  Completion timer
    CheckResult
      AcceptWorkerResult
      Display
        Assign syntax highlighters
        Store snapshot
        Populate OldEdit and NewEdit
        UpdateOverviews
        Navigate / restore positions
      Free worker
      Start                                 if another request is pending
```

## Git commands per preview

These counts cover the preview worker for ordinary text files. They exclude
repository refreshes, editor annotations, and subsequent staging actions.

| Preview | `git cat-file` | `git diff --no-index` | Total |
| --- | ---: | ---: | ---: |
| Unstaged modification | 1 | 1 | 2 |
| Unsaved modification | 1 | 1 | 2 |
| Staged modification | 2 | 1 | 3 |
| Untracked file | 0 | 0 | 0 |
| Staged addition | 1 | 0 | 1 |
| Staged deletion | 1 | 0 | 1 |
| Unstaged deletion | 1 | 0 | 1 |

For modifications, subtract the diff command if the normalized versions
are identical or one side is empty.

## Source map

| Unit | Responsibility |
| --- | --- |
| [uFileRow.pas](../form/frame/uFileRow.pas) | Toggle row selection and notify the file list |
| [uFileList.pas](../form/frame/uFileList.pas) | Dispatch the preview request |
| [uDiffPreview.pas](../source_editor/uDiffPreview.pas) | Manage the virtual tab, worker lifecycle, rendering, and navigation |
| [uComparison.pas](../source_editor/uComparison.pas) | Retrieve contents, parse Git output, and align rows |
| [uWorker.pas](../core/uWorker.pas) | Run Git commands and exchange data over pipes |
| [uLinux.pas](../integration/uLinux.pas) | Handle Linux file snapshots and process operations |
| [uDiff.pas](../source_editor/uDiff.pas) | Parse Git hunk ranges |
| [uGutter.pas](../source_editor/uGutter.pas) | Set line overview markers |
| [uLineIndex.pas](../source_editor/uLineIndex.pas) | Use the cached snapshot for selected-line staging and unstaging |
