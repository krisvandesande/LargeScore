# PDFs to Large Score, on the Mac Pro

**Large Score Converter** (the Mac app in `Converter/`) replaces the steps below:
drag PDFs onto its window, check and fix each piece beside its PDF, and Send to
Library. Audiveris 5.11 (Intel) and Tesseract's English data are inside the app, so
steps 2 and 3 aren't needed; only iCloud Drive (step 1).

To install it: run `scripts/release-converter.sh` on the development Mac (it signs,
notarises and staples), copy `build/converter/Large Score Converter.zip` to the Mac
Pro (AirDrop, iCloud Drive or a USB stick), double-click the zip and drag Large
Score Converter into Applications. Being notarised, it opens like any other app.

**The app watches "PDF In" itself.** PDFs put in iCloud Drive, "Large Score", "PDF In"
(from any Mac, iPad or iPhone, a mailed PDF saved there with Save to Files) are added
to its list and moved to "PDF In", "Added". Settings turns this off. If the old
script below was ever installed on the Mac Pro, remove it, so the two don't both
take the same PDFs: open Terminal in the `scripts/macpro` folder and run
`bash install.sh --remove` (it leaves the folders and files alone).

Also in the app: File, Import from iPhone or iPad, Scan Documents (Continuity Camera:
the iPhone scans a paper part straight into the list); Help, Send Log, which makes a
mail with the log and the chosen piece's PDF attached; Stop Converting while a piece
is being read; and the Mac stays awake until a conversion is done.

## The old script route

For pieces that only exist as a PDF. The Mac Pro (2013, Intel, macOS 12 Monterey)
converts each PDF to MusicXML with Audiveris and puts it, with the PDF beside it,
in a folder in iCloud Drive. The iPad reads that folder: the piece appears in the
library marked "Check against the PDF".

Pieces written in MuseScore don't need any of this: export them as MusicXML
straight into the same iCloud Drive folder.

## Once, on the Mac Pro

1. **iCloud Drive** on (System Preferences, Apple ID, iCloud), signed in with the
   same Apple Account as the iPad.
2. **Audiveris:** download `Audiveris-5.11.0-macosx-x86_64.dmg` (the Intel build)
   from github.com/Audiveris/audiveris/releases and drag Audiveris into
   Applications. It isn't signed by a known developer: the first time, right-click
   it in Applications, choose Open, and confirm. If it doesn't start on Monterey
   (it brings its own Java 25), try the newest earlier release that does.
3. **The converter:** copy the `scripts/macpro` folder from the Large Score
   repository to the Mac Pro, open Terminal there and run `bash install.sh`. It
   makes the folder "Large Score" in iCloud Drive, with "PDF in" inside it, and
   starts watching. `bash install.sh --remove` takes it away again.
4. **MuseScore Studio**, for fixing what Audiveris got wrong (musescore.org). If
   the newest version doesn't install on Monterey, musescore.org keeps older ones.

## Once, on the iPad

Large Score, Settings, Music Folder, Choose Folder: iCloud Drive, "Large Score".

## Every PDF

1. Put the PDF in iCloud Drive, "Large Score", "PDF in" (from any Mac or iPad
   signed in to that Apple Account).
2. Within a minute the Mac Pro converts it. The MusicXML and the PDF appear in
   "Large Score", the PDF moves to "PDF in", "Converted". A PDF that can't be
   read moves to "Not converted"; the log is `~/Library/Logs/LargeScoreConverter.log`.
3. On the iPad the piece appears in the library marked "Check against the PDF".
   Touch and hold its card, Compare with PDF: the original and Large Score's
   engraving side by side. Mark as Checked when it matches.
4. Something wrong: on the iPad, Fix Notes (on the compare screen, or touch and
   hold the card). Tap a note to change its pitch (Higher, Lower, Sharp, Flat,
   Natural), its length, a dot, a tie or a rest, add a note after it or delete
   it; tap a bar to add a rehearsal mark, a tempo word, a dynamic, a fermata or a note, set
   the time signature, set how many bars a rest lasts, or change or delete the
   words written in it. Bars whose notes don't add up to the time
   signature are outlined. Save Fixes keeps the version before, for Restore
   Previous Version.
5. Anything Fix Notes can't do (adding bars, building chords, a second voice):
   open the `.mxl` from "Large Score" in MuseScore Studio on the Mac Pro, fix it,
   and export it as MusicXML over the same file. The iPad takes the new version,
   keeps the notes written on it, and counts it as checked.

## What to expect

Tested 2026-11-22 on a one-voice test part and three real band parts written in
MuseScore (Alaaf 2, baritone; Carnaval de Paris, trombone 1; A Klezmer karnival,
trombone 2; Alexander's Ragtime Band, trombone 2; Alte Kameraden, baritone and
trombone 1; Celebration, trombone; Chérie, baritone sax). Each took under a minute on an Apple silicon Mac; the Mac Pro will
be slower.

- Notes, rhythms, bar lines, slurs, ties, dynamics, accents, staccato, repeats,
  voltas, titles and most words come through. Alexander's Ragtime Band came out
  best: every bar right but three, where a note was stacked into a chord, and
  three missing f dynamics.
- Whole notes need Audiveris told to expect MuseScore's music font (Leland); the
  converter does that. For parts from Finale or Dorico, set `MUSIC_FONT=Bravura`
  in `convert-pdfs.sh`.
- Words need Tesseract's English language file; `install.sh` downloads it (23 MB).
- Seen in the real parts: missed changes to 2/4, multi-bar rests read as one bar
  (so bar numbers drift from the PDF's), dotted half notes read as staccato, a
  trill and a stray second voice added, misread words ("P000 pifJ mosso" for
  "Poco più mosso", "If" for ff) and bar numbers read as words. Bars that don't
  add up are outlined in Fix Notes, which finds most of the rhythm mistakes.
- Accents and staccato read as words (".> . .", "§", rows of dashes): Large Score
  drops words with no letter or digit from converted files when it reads them.
- A part written for another instrument (Chérie, for E♭ baritone sax, played on a
  B♭ baritone): touch and hold the card, Transpose. Written For E♭, Played On B♭:
  up a fourth. Compare and Fix Notes keep showing it as written, like the PDF.

The Mac Pro must be on and logged in for conversion; nothing else needs to stay open.
