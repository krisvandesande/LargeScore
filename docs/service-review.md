# Service review, 2026-11-28

Large Score, Large Score Converter and the website, checked against Kris's global
guidelines (`~/.claude/CLAUDE.md`: Good Services, unslop-ui, chevrons, pills, small
screens and large text, accessibility, speed). Kris: "just build it all". Where a
redesign had three options, the one chosen is named under "Decisions".

Notes are never typed to fix them, and the family names notes do re mi (Note Names
setting, `LargeScore/App/NoteNames.swift`). Name notes through `NoteNames.current`.

## Journeys

- **The reader (on the stand):** setup, pedal pairing, music arriving; a rehearsal
  ("from letter C", "bar 40", repeats, the next piece, a wrong note heard, a breath
  mark); a concert (battery, a brushed Back, a tap in Notes mode).
- **The helper (Kris or family):** a PDF from the ensemble (paper or mail) to the Mac
  Pro, the Converter, checking, Send to Library, the iPad, tonight's programme; the
  grandfather's own exports from his notation program; fixing a bar he flagged; help.
- **The other end:** the ensemble leader talks in bars, letters and repeats; other
  musicians find the app on the website or App Store and need to know which files
  it reads and how to get PDFs converted.

## Decisions (one option per redesign)

1. **First run:** setup goes on after the line thickness: where music comes from
   (the Large Score folder from the Converter, Files, AirDrop), then the pedal (pair
   it in Settings, then press it once to see a page turn here). It ends on the
   library with music in it, or on a clear "waiting for music" state with next steps.
2. **Getting Music:** one status screen in Settings, replacing the Music Folder
   section: iCloud on or off, the Large Score folder found and its last arrival, the
   chosen folder reachable or missing, files waiting for a part, lone PDFs. Each
   state has one plain next step. When something is wrong, the Library shows one line
   at the top that opens this screen.
3. **Reader strip:** Go To (bar number, rehearsal letter, repeat start, segno, coda)
   and visible Previous Page and Next Page in the strip; bars shown as printed ("Bars
   9 to 16"), the page in the piece kept when the reader closes and opens again.
4. **Flag, check and fix:** a ready-made mark "Wrong Note" in Notes. Flagged bars show
   in the Library ("3 bars to fix") and as a list in Compare and Fix Notes, next to the
   PDF; fixing a bar or Mark as Checked clears its flag.
5. **Converter piece window:** fits a 1024 pt wide screen: the inspector is a pane
   that can be hidden (toolbar button, shortcut), music and PDF side by side, the
   music has zoom like the PDF; notes can be chosen with the keyboard and VoiceOver;
   the proofreader ends with "All checked" and Send to Library, ticked as checked.
6. **Converter states:** one state page per piece with real buttons: waiting,
   converting (with Cancel), failed (what to try, Try Again, Remove, Send Log),
   sent, and changed since sent (Send Again).
7. **Website:** largescore.kvds.media, a home page with Help, Converter and Privacy
   pages, English and Dutch. Built in `website/`; deployed only with Kris's go-ahead.

## Gaps, in the order they pay back

### 1. Work lost or music changed without anyone choosing it
- Notes are tied to a bar's count (`Notes/Annotation.swift:11`): a fix that adds or
  removes bars moves every later mark. Tie them to the bar's id (`ls-m…`), moving
  existing notes over once.
- Converter: typed title and composer go only into the sent copy (`PieceView.swift`
  `send()`); keep them, the arranger (new field) and the checked tick with the job.
- Converter: a PDF with several pieces keeps only the first `.mxl`
  (`ConversionQueue.swift:187`); each becomes its own piece.
- Converter: Tesseract's English data is fetched only by the old Mac Pro script
  (`scripts/macpro/install.sh`); bundle it, or every word in the music is lost.
- Converter: bare ⌫, ↑, ↓ and Return act on the music even while a text field has
  focus (`FixPanel.swift:75`, `Proofreader.swift:59`); only when the music has focus.
- Converter: Send deletes old-name files before writing the new ones; write first.
- Converter: Remove throws away fixes without asking.
- iPad: the Add Music list replaces a piece's music without saying so in the row.
- iPad: a written note is lost when its sheet is swiped down; the eraser's undo is
  cleared at every page turn.

### 2. Dead ends
- Reader: "This music could not be read." with no next step; a blank page while
  laying out; "still on its way from iCloud" (should say it opens when it arrives).
- Library: "Nothing found" without Clear Search; "Check against the PDF" on a piece
  with no PDF.
- Add Music: every file failed leaves a dead "Add 0 Pieces"; Add Pieces with an empty
  library has no button.
- Converter: failed, converting and waiting states have no buttons (Try Again and
  Remove only on right-click); "Audiveris couldn't read any music…" gives no advice;
  "Audiveris didn't start." on Apple silicon without Rosetta; "Audiveris is
  missing…" has no link; "The music couldn't be put in iCloud Drive." gives no cause;
  "This music couldn't be shown."; "Nothing left to check." doesn't lead to sending.
- Sync: iCloud off or signed out falls back to a local library silently
  (`LargeScoreApp.swift` `LaunchOptions.container`); a gone folder still shows its
  name; "None" while the iCloud folder is read.
- No help or way to reach a person in either app.

### 3. Missing steps
- Go To bar, letter, repeat start or segno; bar numbers as printed (a pickup bar is
  bar 0; `ScoreLoader.barNumbers`), the same numbers in Fix Notes and the reader.
- The page kept across closing the reader.
- Visible Previous and Next Page (now a hidden left-third tap; Voice Control can't
  turn pages).
- Flag a wrong note in the reader, see the flags where the music is fixed.
- Setup through music and pedal; the Getting Music screen; lone PDFs reported.
- Converter: a watched inbox folder in iCloud Drive (a mailed PDF can reach the Mac
  Pro from anywhere), Import from iPhone (Continuity Camera scan), a word when photos
  or other files are dropped, the Mac kept awake while converting, Cancel.
- Battery: a warning when the iPad is low as a programme or piece opens.

### 4. Decisions not explained
- The part picked in Add Music ("Chosen for your trombone"); what My Part does; the
  music folder ignores My Part when it picks a part.
- Reading settings popover starts on All Music (should be This Piece); its switches
  have no footers; nothing shows key reminders were added by the app.
- Converter: the PDF cut-out missing without a reason; the transpose default; "changed
  since sent".
- Deleting a piece doesn't say which programmes it leaves.

### 5. Consistency, copy, pills
- "Color Mode" beside "Programmes" and "Licences" (British English: Colour); Key has
  three names; "this iPad" in the Mac window; two delete promises (this iPad, every
  device); file names as titles ("converted-by-audiveris"); MusicXML, Audiveris and
  iCloud in messages; "Large Score's engraving" in Compare.
- Pills without round-end padding: the Check pill, the Today pill, `LargeButtonStyle`,
  the shared `Pill` (r × (1 − π/4) extra at each round end).
- `docs/design-decisions.md` still describes the Today tab and the card grid.

### 6. Speed (work in a view's body)
- Library `facts`, `byID`, Select All; Programmes `orderedEntries`, `scores`; the
  reader's page description, bar geometry, mark boxes; Fix Notes `selected…`
  (regular expressions over the whole file per redraw); Converter `checkItems`,
  `firstBarID`, `PDFPlaces.bars` (cache by version, static regex).

### 7. Accessibility (Converter mostly)
- Keyboard and VoiceOver note choice; music zoom; a window narrower than 1310 pt; the
  13 pt note bar and drag label; names for the Sharp or Flat and Length pickers; Bars
  of Rest that ignores a typed word.

### 8. Website
- See Decisions, 7. Screenshots in Apple's frames on a background Kris chooses.

## Built

What was built, and what wasn't, is listed in the commit messages and at the end of
this file once done.
