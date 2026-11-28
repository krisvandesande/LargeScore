#!/usr/bin/env python3
"""Writes the Large Score website's HTML pages (English and Dutch) into website/public."""
import os, sys

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "public")
SITE = "https://largescore.kvds.media"
GITHUB = "https://github.com/krisvandesande/LargeScore"
ZIP = "https://github.com/krisvandesande/LargeScore/releases/latest/download/LargeScoreConverter.zip"

NAV = {
    "en": [("/", "Home"), ("/help/", "Help"), ("/converter/", "Converter")],
    "nl": [("/nl/", "Home"), ("/nl/help/", "Hulp"), ("/nl/converter/", "Converter")],
}
T = {
    "en": dict(skip="Skip to content", pages="Pages", privacy="Privacy", other="Nederlands",
               other_label="Deze site in het Nederlands", source="Source on GitHub",
               foot="Large Score is open source, under the MIT licence. It has no accounts, no tracking and no cookies, and neither does this site."),
    "nl": dict(skip="Naar de inhoud", pages="Pagina's", privacy="Privacy", other="English",
               other_label="This site in English", source="Broncode op GitHub",
               foot="Large Score is open source, onder de MIT-licentie. De app heeft geen accounts, volgt je niet en gebruikt geen cookies, en deze site ook niet."),
}


def page(lang, path, other_path, title, description, body, wide=False):
    t = T[lang]
    other_lang = "nl" if lang == "en" else "en"
    en_path = path if lang == "en" else other_path
    nl_path = path if lang == "nl" else other_path
    nav = "\n".join(
        f'      <li><a href="{href}"{" aria-current=\"page\"" if href == path else ""}>{name}</a></li>'
        for href, name in NAV[lang]
    )
    home = NAV[lang][0][0]
    main_open = '<main id="main" class="home-page">' if wide else '<main id="main">\n  <div class="wrap">'
    main_close = '</main>' if wide else '  </div>\n</main>'
    return f"""<!doctype html>
<html lang="{lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title}</title>
<meta name="description" content="{description}">
<link rel="canonical" href="{SITE}{path}">
<link rel="alternate" hreflang="en" href="{SITE}{en_path}">
<link rel="alternate" hreflang="nl" href="{SITE}{nl_path}">
<link rel="alternate" hreflang="x-default" href="{SITE}{en_path}">
<meta property="og:type" content="website">
<meta property="og:site_name" content="Large Score">
<meta property="og:title" content="{title}">
<meta property="og:description" content="{description}">
<meta property="og:url" content="{SITE}{path}">
<meta property="og:locale" content="{"en_GB" if lang == "en" else "nl_BE"}">
<meta name="color-scheme" content="light dark">
<link rel="icon" href="/favicon-32.png" type="image/png" sizes="32x32">
<link rel="apple-touch-icon" href="/apple-touch-icon.png">
<link rel="stylesheet" href="/css/site.css">
</head>
<body>
<a class="skip" href="#main">{t["skip"]}</a>
<header class="site-header">
  <div class="wide bar">
    <a class="home" href="{home}"><img src="/icon-96.png" width="48" height="48" alt="">Large Score</a>
    <nav aria-label="{t["pages"]}">
      <ul>
{nav}
      <li><a href="{other_path}" lang="{other_lang}" hreflang="{other_lang}" aria-label="{t["other_label"]}">{t["other"]}</a></li>
      </ul>
    </nav>
  </div>
</header>
{main_open}
{body}
{main_close}
<footer class="site-footer">
  <div class="wide">
    <ul>
      <li><a href="{"/privacy/" if lang == "en" else "/nl/privacy/"}">{t["privacy"]}</a></li>
      <li><a href="{GITHUB}">{t["source"]}</a></li>
      <li><a href="{other_path}" lang="{other_lang}" hreflang="{other_lang}" aria-label="{t["other_label"]}">{t["other"]}</a></li>
    </ul>
    <p>{t["foot"]}</p>
  </div>
</footer>
</body>
</html>
"""


def shot(comment):
    # An empty figure is hidden by CSS (.shot:empty) until the picture is put in.
    return f'<figure class="shot"><!-- framed screenshot goes here: {comment} --></figure>'


# ---------------------------------------------------------------- Home

HOME_TEXT = {
"en": dict(
  h1="Sheet music at your own size",
  lede="Large Score shows only your part, as large as your eyes need, with as few bars a line as that takes.",
  status="Coming to the App Store.",
  devices="For the 11-inch and 13-inch iPad, and the Mac.",
  badge='App Store badge goes here once the app is released: <a href="https://apps.apple.com/app/id6837723299"><img src="/app-store-badge.svg" alt="Download on the App Store" width="160" height="54"></a>',
  printed="As printed on A4",
  printed_alt="A part printed on an A4 page: three lines of small music, six bars a line.",
  large="In Large Score",
  large_alt="The same part in Large Score: large, bold music, two bars a line.",
  story_h="Made for one musician",
  story="Large Score is made to keep you performing music as long as you want to, even if your eyesight goes bad. We created this app for my grandfather, who in his nineties is still a passionate musician. His eyesight might be going, but his spirit isn't, so we built Large Score. This app takes MusicXML files and resizes them live, matched to your instrument. You can scale your bars up or down, which enables you to keep playing as long as possible.",
  size_h="A size chosen by looking",
  size="Choose the size by looking at real music in your own clef. Make the lines and note heads bolder. Each page is filled before you turn, and at the largest sizes the part reads as one line, a screen at a time.",
  size_alt="The same two bars at three sizes.",
  keys_h="Key reminders",
  keys="The key's sharps and flats can be printed on every note they apply to, so you never have to keep the key in your head.",
  keys_off="As written", keys_off_alt="Two bars in F major as written: the B has no flat of its own.",
  keys_on="With key reminders", keys_on_alt="The same two bars with key reminders: the B is printed with its flat.",
  colours_h="Three ways to read",
  colours="Black on white, white on black, or yellow on black, for the light on the stage and the eyes that read it.",
  m1="Black on white", m2="White on black", m3="Yellow on black",
  more_h="And on the stand",
  more=[
    ("Only your part", "Choose the part you play, or several parts to read together."),
    ("Pages turn with a pedal", "A tap, a swipe or a Bluetooth page-turn pedal. A half-page turn shows the top of the next page first."),
    ("Go to a bar or letter", "When the conductor says “from letter C”, tap Go To and then C. Bars are numbered as printed."),
    ("Programmes", "The pieces for a rehearsal or concert in order. Turning past the last page goes straight on to the next piece."),
    ("Notes on the music", "Write with Apple Pencil, or add breath marks, fermatas and fingerings. Mark a wrong note so it can be fixed."),
    ("Repeats in playing order", "Repeated bars are printed again where they're played, with D.C., D.S. and Coda followed, so pages only turn forward."),
    ("A part for another instrument", "Large Score moves it to your key and clef."),
    ("Note names your way", "C D E or Do Re Mi, wherever notes are named."),
  ],
  band_h="Only have a PDF?",
  band="<strong>Large Score Converter</strong> reads a PDF of printed music on a Mac, shows it beside the PDF so you can fix what it read wrong, and sends it to your iPad.",
  band_button="About Large Score Converter",
  conv_href="/converter/",
  need_h="What you need",
  need='''    <p>A MusicXML file of the piece: MuseScore, Sibelius, Dorico and Finale all export it. Or a PDF and a Mac for Large Score Converter.</p>
    <p>An 11-inch or 13-inch iPad with iPadOS 26 or later, or a Mac with macOS 26 or later. Your library, programmes and notes reach your other devices through your own iCloud.</p>
    <p>Works with Voice Control and larger text. In English and Dutch.</p>
    <p>Large Score is open source, and its music is engraved with Verovio. <a href="/help/">Help with Large Score</a></p>''',
),
"nl": dict(
  h1="Bladmuziek op je eigen grootte",
  lede="Large Score toont alleen je eigen partij, zo groot als je ogen nodig hebben, met zo weinig maten per regel als daarvoor nodig is.",
  status="Binnenkort in de App Store.",
  devices="Voor de iPad van 11 en 13 inch, en de Mac.",
  badge='App Store-badge komt hier zodra de app uit is: <a href="https://apps.apple.com/be/app/id6837723299"><img src="/app-store-badge-nl.svg" alt="Download in de App Store" width="160" height="54"></a>',
  printed="Zoals gedrukt op A4",
  printed_alt="Een partij gedrukt op een A4-pagina: drie regels kleine muziek, zes maten per regel.",
  large="In Large Score",
  large_alt="Dezelfde partij in Large Score: grote, vette muziek, twee maten per regel.",
  story_h="Gemaakt voor één muzikant",
  story="Large Score is gemaakt om je muziek te laten spelen zo lang je wilt, ook als je ogen slechter worden. We maakten deze app voor mijn grootvader, die op zijn negentigste nog altijd een gepassioneerd muzikant is. Zijn ogen laten het misschien afweten, zijn geest niet, en daarom bouwden we Large Score. De app neemt MusicXML-bestanden en zet ze meteen op de juiste grootte, afgestemd op je instrument. Je maakt je maten groter of kleiner, zodat je zo lang mogelijk kunt blijven spelen.",
  size_h="Een grootte die je kiest door te kijken",
  size="Kies de grootte door naar echte muziek in je eigen sleutel te kijken. Maak lijnen en nootkoppen dikker. Elke pagina wordt gevuld voor je omslaat, en op de grootste formaten lees je de partij als één regel, scherm per scherm.",
  size_alt="Dezelfde twee maten in drie groottes.",
  keys_h="Voortekenherinneringen",
  keys="De kruisen en mollen van de toonsoort kunnen bij elke noot staan waarvoor ze gelden, zodat je de toonsoort niet hoeft te onthouden.",
  keys_off="Zoals geschreven", keys_off_alt="Twee maten in F groot zoals geschreven: de si heeft geen eigen mol.",
  keys_on="Met voortekenherinneringen", keys_on_alt="Dezelfde twee maten met voortekenherinneringen: de si staat er met zijn mol.",
  colours_h="Drie manieren om te lezen",
  colours="Zwart op wit, wit op zwart of geel op zwart, voor het licht op het podium en de ogen die lezen.",
  m1="Zwart op wit", m2="Wit op zwart", m3="Geel op zwart",
  more_h="En op de lessenaar",
  more=[
    ("Alleen je eigen partij", "Kies de partij die je speelt, of meerdere partijen om samen te lezen."),
    ("Omslaan met een pedaal", "Een tik, een veeg of een bluetooth-pedaal. Bij een halve paginaomslag zie je eerst de bovenkant van de volgende pagina."),
    ("Naar een maat of letter", "Zegt de dirigent “vanaf letter C”, tik dan op Ga naar en op C. De maten zijn genummerd zoals gedrukt."),
    ("Programma's", "De stukken voor een repetitie of concert op volgorde. Voorbij de laatste pagina kom je meteen bij het volgende stuk."),
    ("Notities op de muziek", "Schrijf met Apple Pencil, of voeg ademtekens, fermates en vingerzettingen toe. Markeer een foute noot zodat ze verbeterd kan worden."),
    ("Herhalingen in speelvolgorde", "Herhaalde maten staan opnieuw waar ze gespeeld worden, met D.C., D.S. en Coda gevolgd, zodat je alleen vooruit bladert."),
    ("Een partij voor een ander instrument", "Large Score zet ze in jouw toonsoort en sleutel."),
    ("Notennamen zoals jij ze zegt", "C D E of Do Re Mi, overal waar noten een naam krijgen."),
  ],
  band_h="Heb je alleen een pdf?",
  band="<strong>Large Score Converter</strong> leest een pdf van gedrukte muziek op een Mac, toont ze naast de pdf zodat je verbetert wat hij verkeerd las, en stuurt ze naar je iPad.",
  band_button="Over Large Score Converter",
  conv_href="/nl/converter/",
  need_h="Wat je nodig hebt",
  need='''    <p>Een MusicXML-bestand van het stuk: MuseScore, Sibelius, Dorico en Finale exporteren het allemaal. Of een pdf en een Mac voor Large Score Converter.</p>
    <p>Een iPad van 11 of 13 inch met iPadOS 26 of later, of een Mac met macOS 26 of later. Je bibliotheek, programma's en notities komen via je eigen iCloud op je andere apparaten.</p>
    <p>Werkt met Spraakbediening en grotere tekst. In het Engels en het Nederlands.</p>
    <p>Large Score is open source, en de muziek wordt gezet met Verovio. <a href="/nl/help/">Hulp bij Large Score</a></p>''',
),
}


def home(t):
    sizes = "\n".join(
        f'    <figure class="card w{w}"><div class="paper"><img src="/img/music/excerpt.svg" alt="" width="720" height="250"></div></figure>'
        for w in (52, 74, 100))
    more = "\n".join(f'    <div><dt>{a}</dt><dd>{b}</dd></div>' for a, b in t["more"])
    return f'''
<section class="wide hero">
  <div>
    <h1>{t["h1"]}</h1>
    <p class="lede">{t["lede"]}</p>
    <p class="status">{t["status"]}<span>{t["devices"]}</span></p>
    <!-- {t["badge"]} -->
  </div>
  <div class="stand">
    <figure class="sheet printed">
      <img src="/img/music/printed.svg" alt="{t["printed_alt"]}" width="2100" height="2970">
      <figcaption>{t["printed"]}</figcaption>
    </figure>
    <figure class="sheet large">
      <img src="/img/music/large.svg" alt="{t["large_alt"]}" width="700" height="732">
      <figcaption>{t["large"]}</figcaption>
    </figure>
  </div>
</section>

<section class="story">
  <div class="wide">
    <h2>{t["story_h"]}</h2>
    <p>{t["story"]}</p>
  </div>
</section>

<div class="wide showcase">
<section class="feature">
  <div>
    <h2>{t["size_h"]}</h2>
    <p>{t["size"]}</p>
  </div>
  <div class="pair" role="img" aria-label="{t["size_alt"]}">
{sizes}
  </div>
</section>

<section class="feature">
  <div>
    <h2>{t["keys_h"]}</h2>
    <p>{t["keys"]}</p>
  </div>
  <div class="pair">
    <figure class="card"><div class="paper"><img src="/img/music/reminders-off.svg" alt="{t["keys_off_alt"]}" width="860" height="305"></div><figcaption>{t["keys_off"]}</figcaption></figure>
    <figure class="card"><div class="paper"><img src="/img/music/reminders-on.svg" alt="{t["keys_on_alt"]}" width="860" height="305"></div><figcaption>{t["keys_on"]}</figcaption></figure>
  </div>
</section>

<section class="feature stacked">
  <div>
    <h2>{t["colours_h"]}</h2>
    <p>{t["colours"]}</p>
  </div>
  <ul class="modes">
    <li><div class="mode paper" role="img" aria-label="{t["m1"]}"><span class="ink"></span></div><p>{t["m1"]}</p></li>
    <li><div class="mode night" role="img" aria-label="{t["m2"]}"><span class="ink"></span></div><p>{t["m2"]}</p></li>
    <li><div class="mode yellow" role="img" aria-label="{t["m3"]}"><span class="ink"></span></div><p>{t["m3"]}</p></li>
  </ul>
</section>
</div>

<section class="wide more">
  <h2>{t["more_h"]}</h2>
  <dl>
{more}
  </dl>
</section>

<section class="band">
  <div class="wide">
    <h2>{t["band_h"]}</h2>
    <p>{t["band"]}</p>
    <a class="button" href="{t["conv_href"]}">{t["band_button"]}</a>
  </div>
</section>

<section class="wide facts">
  <h2>{t["need_h"]}</h2>
  <div class="cols">
{t["need"]}
  </div>
</section>
'''


HOME_EN = home(HOME_TEXT["en"])
HOME_NL = home(HOME_TEXT["nl"])

# ---------------------------------------------------------------- Help

def toc(items, heading):
    lis = "\n".join(f'    <li><a href="#{i}">{n}</a></li>' for i, n in items)
    return f'<nav class="toc" aria-labelledby="toc-title">\n  <h2 id="toc-title">{heading}</h2>\n  <ol>\n{lis}\n  </ol>\n</nav>'

HELP_EN_ITEMS = [
    ("music", "Getting music onto the iPad"),
    ("part", "Choosing your part"),
    ("size", "The size of the music"),
    ("pedal", "Turning pages with a pedal"),
    ("go-to", "Going to a bar or rehearsal letter"),
    ("programmes", "Programmes"),
    ("notes", "Notes and the Wrong Note mark"),
    ("checking", "Checking converted music against the PDF"),
    ("note-names", "Note names"),
    ("icloud", "iCloud on your devices"),
    ("not-arriving", "When music doesn't arrive"),
    ("contact", "Contact"),
]

HELP_EN = f"""
<h1>Help</h1>
{toc(HELP_EN_ITEMS, "On this page")}

<h2 id="music">Getting music onto the iPad</h2>
<p>Large Score reads MusicXML files (<code>.musicxml</code>, <code>.mxl</code> or <code>.xml</code>). There are four ways to add them.</p>
<h3>From Large Score Converter</h3>
<p>On a Mac, <a href="/converter/">Large Score Converter</a> turns a PDF into music and Send to Library puts it in the Large Score folder in iCloud Drive. Music in that folder is added to the library by itself, usually within a minute.</p>
<h3>From Files</h3>
<p>In the Library, tap Add Music and choose the files, from the iPad, iCloud Drive, Google Drive or any place Files shows.</p>
<h3>With AirDrop</h3>
<p>Send the file to the iPad with AirDrop and choose Large Score to open it.</p>
<h3>From a folder your notation program exports into</h3>
<p>In Settings, Getting Music, tap Choose Folder and pick the folder your notation program saves its MusicXML into. New and changed files are added whenever Large Score comes to the front. A new version replaces the music of the piece and keeps your notes.</p>

<h2 id="part">Choosing your part</h2>
<p>When you add a piece, choose the part you play, or several parts to read together. To change it later, open the piece's menu in the Library and choose Change Parts.</p>
<p>If the part is written for another instrument, choose For Another Instrument: Large Score moves it to your key and clef.</p>

<h2 id="size">The size of the music</h2>
<p>In Settings, Music Size shows real music in your own clef. Put the iPad on your stand and pick the size you read without effort. In the same place you can make the lines and note heads bolder, give the lines of music more or less space, and choose black on white, white on black or yellow on black.</p>
<p>A piece can have a size of its own: while reading, open the settings in the strip at the foot of the screen and choose Size for This Piece.</p>

<h2 id="pedal">Turning pages with a pedal</h2>
<p>Any Bluetooth page-turn pedal that acts as a keyboard works.</p>
<ol>
  <li>Put the pedal in pairing mode, as its manual describes.</li>
  <li>On the iPad, open the Settings app, then Bluetooth, and tap the pedal's name.</li>
  <li>Open a piece in Large Score and press the pedal once. The page turns.</li>
</ol>
<p>Most pedals can send different keys. Large Score turns forward on <kbd>Right arrow</kbd>, <kbd>Down arrow</kbd>, <kbd>Page Down</kbd> and <kbd>Space</kbd>, and back on <kbd>Left arrow</kbd>, <kbd>Up arrow</kbd> and <kbd>Page Up</kbd>. If the pedal does nothing, switch it to its arrow or page mode.</p>
<p>With Half-Page Turns on, a turn shows the top of the next page first, so you can read ahead while you finish the bottom.</p>

<h2 id="go-to">Going to a bar or rehearsal letter</h2>
<p>When the conductor says "from letter C" or "bar 40", tap Go To in the strip at the foot of the reader, then tap the letter, or tap the bar number on the keypad. The bar is marked for a moment. Bars are numbered as they're printed.</p>

<h2 id="programmes">Programmes</h2>
<p>A programme lists the pieces for a rehearsal or concert, in the order you play them. In Programmes, tap New Programme and add pieces; from the Library, a piece can also be added with Add to Programme.</p>
<p>Large Score opens on today's programme. Turning past the last page of a piece goes straight on to the next one.</p>

<h2 id="notes">Notes and the Wrong Note mark</h2>
<p>Tap Notes in the reader to write on the music with Apple Pencil or a finger, or to add breath marks, fermatas, fingerings, and circled or highlighted bars. Notes stay with their bar at any size, and through a new version of the piece.</p>
<p>When you hear a wrong note, put the Wrong Note mark on its bar. Bars marked this way are listed in the Library and next to the PDF when the music is checked, so whoever fixes it knows where to look. Fixing the bar, or marking the piece as checked, clears the mark.</p>

<h2 id="checking">Checking converted music against the PDF</h2>
<p>Reading printed music is never perfect, so music converted from a PDF is marked "Check against the PDF" in the Library until someone has checked it.</p>
<ol>
  <li>Open the piece's menu and choose Compare with PDF: the music and the original PDF are shown side by side.</li>
  <li>Tap Fix Notes, then tap a note or a bar to fix it.</li>
  <li>When it matches, tap Mark as Checked.</li>
</ol>
<p>The same check can be done on the Mac in Large Score Converter before the music is sent. Ticking Checked Against the PDF there means the iPad doesn't mark it.</p>

<h2 id="note-names">Note names</h2>
<p>Where Large Score names a note, for example in Fix Notes, it uses C D E or Do Re Mi. Choose which in Settings, Note Names.</p>

<h2 id="icloud">iCloud on your devices</h2>
<p>Your library, programmes, notes and settings are kept in your own iCloud, so they reach your other iPad or Mac. Nobody else can see them, the developer included.</p>
<ul>
  <li>Sign in with the same Apple Account on every device, and on the Mac that runs Large Score Converter.</li>
  <li>Turn on iCloud Drive on each of them: on the iPad in the Settings app, under your name, then iCloud; on a Mac in System Settings (System Preferences on older Macs), the same way.</li>
  <li>Keep some free space in iCloud: a full iCloud stops new music from arriving.</li>
</ul>

<h2 id="not-arriving">When music doesn't arrive</h2>
<ul>
  <li><strong>Sent from the Converter.</strong> Check that the Mac and the iPad use the same Apple Account and that iCloud Drive is on for both. In the Files app on the iPad, open iCloud Drive, then Large Score: if the piece is there with a cloud symbol, tap it once to download it.</li>
  <li><strong>A PDF on its own.</strong> Large Score reads MusicXML, not PDFs. Convert the PDF with <a href="/converter/">Large Score Converter</a> first.</li>
  <li><strong>A file that won't open.</strong> If Large Score says the file couldn't be opened, check in Files that it has finished downloading, then add it again. If it says the MusicXML is written bar by bar, export it again from your notation program as a standard MusicXML file.</li>
  <li><strong>A folder that stopped being read.</strong> If the folder was moved or renamed, choose it again in Settings, Getting Music.</li>
</ul>

<h2 id="contact">Contact</h2>
<p>Questions, problems or ideas: mail <a href="mailto:contact@kvds.media">contact@kvds.media</a>. Say which device you use, and for the Converter, send the log with Help, Send Log.</p>
<p>Large Score's source and its list of known issues are on GitHub: <a href="{GITHUB}">github.com/krisvandesande/LargeScore</a>.</p>
"""

HELP_NL_ITEMS = [
    ("muziek", "Muziek op de iPad zetten"),
    ("partij", "Je partij kiezen"),
    ("grootte", "De grootte van de muziek"),
    ("pedaal", "Omslaan met een pedaal"),
    ("ga-naar", "Naar een maat of repetitieletter gaan"),
    ("programmas", "Programma's"),
    ("notities", "Notities en het teken Foute noot"),
    ("nakijken", "Omgezette muziek met de pdf vergelijken"),
    ("notennamen", "Notennamen"),
    ("icloud", "iCloud op je apparaten"),
    ("komt-niet", "Als muziek niet aankomt"),
    ("contact", "Contact"),
]

HELP_NL = f"""
<h1>Hulp</h1>
{toc(HELP_NL_ITEMS, "Op deze pagina")}

<h2 id="muziek">Muziek op de iPad zetten</h2>
<p>Large Score leest MusicXML-bestanden (<code>.musicxml</code>, <code>.mxl</code> of <code>.xml</code>). Je kunt ze op vier manieren toevoegen.</p>
<h3>Met Large Score Converter</h3>
<p>Op een Mac zet <a href="/nl/converter/">Large Score Converter</a> een pdf om naar muziek, en Naar bibliotheek zet ze in de map Large Score in iCloud Drive. Muziek in die map komt vanzelf in de bibliotheek, meestal binnen een minuut.</p>
<h3>Uit Bestanden</h3>
<p>Tik in de Bibliotheek op Voeg muziek toe en kies de bestanden, van de iPad, iCloud Drive, Google Drive of elke plek die Bestanden toont.</p>
<h3>Met AirDrop</h3>
<p>Stuur het bestand met AirDrop naar de iPad en kies Large Score om het te openen.</p>
<h3>Uit een map waarin je notatieprogramma exporteert</h3>
<p>Tik in Instellingen, Muziek ontvangen, op Kies map en kies de map waarin je notatieprogramma zijn MusicXML bewaart. Nieuwe en gewijzigde bestanden worden toegevoegd telkens Large Score op de voorgrond komt. Een nieuwe versie vervangt de muziek van het stuk en behoudt je notities.</p>

<h2 id="partij">Je partij kiezen</h2>
<p>Als je een stuk toevoegt, kies je de partij die je speelt, of meerdere partijen om samen te lezen. Om dat later te veranderen, open je het menu van het stuk in de Bibliotheek en kies je Wijzig partijen.</p>
<p>Is de partij voor een ander instrument geschreven, kies dan Voor een ander instrument: Large Score zet ze in jouw toonsoort en sleutel.</p>

<h2 id="grootte">De grootte van de muziek</h2>
<p>In Instellingen toont Muziekgrootte echte muziek in je eigen sleutel. Zet de iPad op je lessenaar en kies de grootte die je zonder moeite leest. Op dezelfde plek maak je lijnen en nootkoppen dikker, geef je de regels meer of minder ruimte, en kies je zwart op wit, wit op zwart of geel op zwart.</p>
<p>Een stuk kan een eigen grootte krijgen: open tijdens het lezen de instellingen in de strook onderaan het scherm en kies Grootte voor dit stuk.</p>

<h2 id="pedaal">Omslaan met een pedaal</h2>
<p>Elk bluetooth-pedaal om bladzijden om te slaan dat zich als toetsenbord gedraagt, werkt.</p>
<ol>
  <li>Zet het pedaal in koppelstand, zoals de handleiding beschrijft.</li>
  <li>Open op de iPad de app Instellingen, dan Bluetooth, en tik op de naam van het pedaal.</li>
  <li>Open een stuk in Large Score en druk één keer op het pedaal. De pagina slaat om.</li>
</ol>
<p>De meeste pedalen kunnen verschillende toetsen sturen. Large Score slaat vooruit om bij <kbd>Pijl rechts</kbd>, <kbd>Pijl omlaag</kbd>, <kbd>Page Down</kbd> en <kbd>Spatie</kbd>, en terug bij <kbd>Pijl links</kbd>, <kbd>Pijl omhoog</kbd> en <kbd>Page Up</kbd>. Doet het pedaal niets, zet het dan in zijn pijl- of paginastand.</p>
<p>Met Halve paginaomslag aan zie je eerst de bovenkant van de volgende pagina, zodat je vooruit kunt lezen terwijl je onderaan verder speelt.</p>

<h2 id="ga-naar">Naar een maat of repetitieletter gaan</h2>
<p>Zegt de dirigent "vanaf letter C" of "maat 40", tik dan in de strook onderaan de lezer op Ga naar, en tik op de letter of tik het maatnummer op het toetsenblok. De maat wordt even gemarkeerd. De maten zijn genummerd zoals ze gedrukt staan.</p>

<h2 id="programmas">Programma's</h2>
<p>Een programma zet de stukken voor een repetitie of concert op een rij, in de volgorde waarin je ze speelt. Tik in Programma's op Nieuw programma en voeg stukken toe; vanuit de Bibliotheek kan een stuk ook met Voeg toe aan programma.</p>
<p>Large Score opent op het programma van vandaag. Wie voorbij de laatste pagina van een stuk omslaat, komt meteen bij het volgende.</p>

<h2 id="notities">Notities en het teken Foute noot</h2>
<p>Tik in de lezer op Notities om op de muziek te schrijven met Apple Pencil of een vinger, of om ademtekens, fermates, vingerzettingen en omcirkelde of gemarkeerde maten toe te voegen. Notities blijven bij hun maat, op elke grootte en bij een nieuwe versie van het stuk.</p>
<p>Hoor je een foute noot, zet dan het teken Foute noot op die maat. Zo gemarkeerde maten staan in de Bibliotheek en naast de pdf als de muziek nagekeken wordt, zodat wie ze verbetert weet waar te kijken. Het teken verdwijnt als de maat verbeterd is of als het stuk als nagekeken gemarkeerd wordt.</p>

<h2 id="nakijken">Omgezette muziek met de pdf vergelijken</h2>
<p>Gedrukte muziek lezen gaat nooit foutloos, dus muziek die van een pdf is omgezet, krijgt in de Bibliotheek het teken "Vergelijk met de pdf" tot iemand ze heeft nagekeken.</p>
<ol>
  <li>Open het menu van het stuk en kies Vergelijk met pdf: de muziek en de oorspronkelijke pdf staan naast elkaar.</li>
  <li>Tik op Verbeter noten en tik dan op een noot of een maat om ze te verbeteren.</li>
  <li>Klopt alles, tik dan op Markeer als nagekeken.</li>
</ol>
<p>Hetzelfde kan op de Mac in Large Score Converter, voor de muziek verstuurd wordt. Vink je daar Nagekeken met de pdf aan, dan markeert de iPad het stuk niet.</p>

<h2 id="notennamen">Notennamen</h2>
<p>Waar Large Score een noot een naam geeft, bijvoorbeeld bij Verbeter noten, gebruikt het C D E of Do Re Mi. Kies wat je wilt in Instellingen, Notennamen.</p>

<h2 id="icloud">iCloud op je apparaten</h2>
<p>Je bibliotheek, programma's, notities en instellingen staan in je eigen iCloud, zodat ze op je andere iPad of Mac komen. Niemand anders kan ze zien, ook de ontwikkelaar niet.</p>
<ul>
  <li>Log op elk apparaat in met hetzelfde Apple Account, ook op de Mac met Large Score Converter.</li>
  <li>Zet iCloud Drive op elk ervan aan: op de iPad in de app Instellingen, onder je naam, dan iCloud; op een Mac in Systeeminstellingen (Systeemvoorkeuren op oudere Macs), op dezelfde manier.</li>
  <li>Houd wat ruimte vrij in iCloud: een volle iCloud houdt nieuwe muziek tegen.</li>
</ul>

<h2 id="komt-niet">Als muziek niet aankomt</h2>
<ul>
  <li><strong>Verstuurd vanuit de Converter.</strong> Controleer of de Mac en de iPad hetzelfde Apple Account gebruiken en of iCloud Drive op beide aanstaat. Open op de iPad de app Bestanden, dan iCloud Drive, dan Large Score: staat het stuk er met een wolkje, tik er dan één keer op om het te downloaden.</li>
  <li><strong>Alleen een pdf.</strong> Large Score leest MusicXML, geen pdf's. Zet de pdf eerst om met <a href="/nl/converter/">Large Score Converter</a>.</li>
  <li><strong>Een bestand dat niet opent.</strong> Zegt Large Score dat het bestand niet geopend kon worden, controleer dan in Bestanden of het helemaal gedownload is en voeg het opnieuw toe. Zegt het dat de MusicXML per maat geschreven is, exporteer het dan opnieuw vanuit je notatieprogramma als standaard MusicXML-bestand.</li>
  <li><strong>Een map die niet meer gelezen wordt.</strong> Is de map verplaatst of hernoemd, kies ze dan opnieuw in Instellingen, Muziek ontvangen.</li>
</ul>

<h2 id="contact">Contact</h2>
<p>Vragen, problemen of ideeën: mail naar <a href="mailto:contact@kvds.media">contact@kvds.media</a>. Zeg welk toestel je gebruikt, en stuur voor de Converter het logboek mee met Help, Stuur logboek.</p>
<p>De broncode van Large Score en de lijst met bekende problemen staan op GitHub: <a href="{GITHUB}">github.com/krisvandesande/LargeScore</a>.</p>
"""

# ---------------------------------------------------------------- Converter

CONV_EN = f"""
<h1>Large Score Converter</h1>
<p class="lede">Turns a PDF of printed music into music Large Score can lay out.</p>

<p>Drag PDFs onto the Converter on a Mac. It reads the printed music, shows Large Score's version beside the PDF, and lets you check it and fix wrong notes before it goes anywhere. Send to Library puts the music and its PDF in the Large Score folder in iCloud Drive, and the iPad adds it to the library by itself.</p>

<a class="button" href="{ZIP}">Download Large Score Converter</a>
<p>A zip file of about 100 MB. Free, and open source.</p>

{shot("the Converter on a Mac, music beside the PDF")}

<h2>What you need</h2>
<ul>
  <li>A Mac with macOS 12 Monterey or later, with an Intel processor or Apple silicon.</li>
  <li>On Apple silicon, Rosetta, because the music reader is built for Intel. The Converter says so when it's missing, with an Install Rosetta button that opens Apple's instructions. You can also open Terminal, type this and press Return: <code class="command"><span>softwareupdate</span> <span>--install-rosetta</span></code></li>
  <li>iCloud Drive turned on, with the same Apple Account as the iPad.</li>
</ul>

<h2>The first time</h2>
<ol>
  <li>Open the downloaded zip file. The Mac unpacks it to Large Score Converter.</li>
  <li>Drag Large Score Converter to the Applications folder.</li>
  <li>Open it from Applications. The Mac may ask whether you want to open an app downloaded from the internet: choose Open. The Converter is signed and checked by Apple.</li>
</ol>

<h2>Updates</h2>
<p>The Converter looks for a new version once a day and installs it by itself. To look straight away, choose Check for Updates in the Large Score Converter menu.</p>

<h2>Checking the music</h2>
<p>Reading printed music is never perfect. Each converted piece is shown next to its PDF with the same Fix Notes tools as on the iPad. Tick Checked Against the PDF before sending, or leave it for later: the iPad marks unchecked music so it can be checked there. See <a href="/help/#checking">checking converted music</a> in Help.</p>

<h2>Licences</h2>
<p>Large Score Converter is free software under the MIT licence. Source: <a href="{GITHUB}">github.com/krisvandesande/LargeScore</a>.</p>
<p>It includes:</p>
<ul>
  <li>Audiveris 5.11.0 for reading the music, under the AGPL-3.0, unmodified, with its Java runtime (OpenJDK, GPL-2.0 with the Classpath Exception), Tesseract (Apache-2.0) and Leptonica (BSD-2-Clause). Source: <a href="https://github.com/Audiveris/audiveris/tree/5.11.0">github.com/Audiveris/audiveris</a>.</li>
  <li>Verovio for engraving, under the LGPL-3.0, unmodified. Source: <a href="https://github.com/rism-digital/verovio">github.com/rism-digital/verovio</a>.</li>
  <li>Sparkle for updates, under the MIT licence. Source: <a href="https://github.com/sparkle-project/Sparkle">github.com/sparkle-project/Sparkle</a>.</li>
</ul>
"""

CONV_NL = f"""
<h1>Large Score Converter</h1>
<p class="lede">Zet een pdf van gedrukte muziek om naar muziek die Large Score kan opmaken.</p>

<p>Sleep pdf's naar de Converter op een Mac. Hij leest de gedrukte muziek, toont de versie van Large Score naast de pdf, en laat je ze nakijken en foute noten verbeteren voor ze ergens heen gaat. Naar bibliotheek zet de muziek en haar pdf in de map Large Score in iCloud Drive, en de iPad voegt ze vanzelf aan de bibliotheek toe.</p>

<a class="button" href="{ZIP}">Download Large Score Converter</a>
<p>Een zipbestand van ongeveer 100 MB. Gratis, en open source.</p>

{shot("de Converter op een Mac, muziek naast de pdf")}

<h2>Wat je nodig hebt</h2>
<ul>
  <li>Een Mac met macOS 12 Monterey of later, met een Intel-processor of Apple silicon.</li>
  <li>Op Apple silicon: Rosetta, omdat het lezen van de muziek voor Intel gemaakt is. De Converter zegt het als het ontbreekt, met een knop Installeer Rosetta die de uitleg van Apple opent. Je kunt ook Terminal openen, dit typen en op Return drukken: <code class="command"><span>softwareupdate</span> <span>--install-rosetta</span></code></li>
  <li>iCloud Drive aan, met hetzelfde Apple Account als de iPad.</li>
</ul>

<h2>De eerste keer</h2>
<ol>
  <li>Open het gedownloade zipbestand. De Mac pakt het uit tot Large Score Converter.</li>
  <li>Sleep Large Score Converter naar de map Programma's.</li>
  <li>Open het vanuit Programma's. De Mac vraagt misschien of je een app van het internet wilt openen: kies Open. De Converter is ondertekend en door Apple nagekeken.</li>
</ol>

<h2>Updates</h2>
<p>De Converter zoekt één keer per dag naar een nieuwe versie en installeert ze vanzelf. Wil je meteen kijken, kies dan Zoek naar updates in het menu Large Score Converter.</p>

<h2>De muziek nakijken</h2>
<p>Gedrukte muziek lezen gaat nooit foutloos. Elk omgezet stuk staat naast zijn pdf, met dezelfde Verbeter noten als op de iPad. Vink Nagekeken met de pdf aan voor je verstuurt, of laat het voor later: de iPad markeert muziek die nog niet nagekeken is, zodat het daar kan. Zie <a href="/nl/help/#nakijken">omgezette muziek nakijken</a> in Hulp.</p>

<h2>Licenties</h2>
<p>Large Score Converter is vrije software onder de MIT-licentie. Broncode: <a href="{GITHUB}">github.com/krisvandesande/LargeScore</a>.</p>
<p>Hij bevat:</p>
<ul>
  <li>Audiveris 5.11.0 om de muziek te lezen, onder de AGPL-3.0, ongewijzigd, met zijn Java-omgeving (OpenJDK, GPL-2.0 met de Classpath Exception), Tesseract (Apache-2.0) en Leptonica (BSD-2-Clause). Broncode: <a href="https://github.com/Audiveris/audiveris/tree/5.11.0">github.com/Audiveris/audiveris</a>.</li>
  <li>Verovio om de muziek te zetten, onder de LGPL-3.0, ongewijzigd. Broncode: <a href="https://github.com/rism-digital/verovio">github.com/rism-digital/verovio</a>.</li>
  <li>Sparkle voor updates, onder de MIT-licentie. Broncode: <a href="https://github.com/sparkle-project/Sparkle">github.com/sparkle-project/Sparkle</a>.</li>
</ul>
"""

# ---------------------------------------------------------------- Privacy

PRIV_EN = """
<h1>Privacy</h1>
<p class="lede">Large Score doesn't collect any information about you.</p>
<p>The app has no accounts, no analytics, no advertising and no servers of its own. The music you add, your programmes, your notes and your settings stay on your iPad or Mac. If iCloud is on, Apple keeps them in your own private iCloud storage so they reach your other devices; the developer can't see them.</p>
<p>Large Score only opens files you choose to give it.</p>
<p>Large Score Converter works the same way: it reads the PDFs you give it on your own Mac and puts the music in your own iCloud Drive. Once a day it asks GitHub whether a new version is out, which is how it installs updates by itself.</p>
<p>This website has no cookies, no analytics and no trackers, and loads nothing from other sites.</p>
<h2>Questions</h2>
<p>Mail <a href="mailto:contact@kvds.media">contact@kvds.media</a>.</p>
"""

PRIV_NL = """
<h1>Privacy</h1>
<p class="lede">Large Score verzamelt geen gegevens over jou.</p>
<p>De app heeft geen accounts, geen analyse, geen reclame en geen eigen servers. De muziek die je toevoegt, je programma's, je notities en je instellingen blijven op je iPad of Mac. Staat iCloud aan, dan bewaart Apple ze in je eigen privé-iCloud-opslag, zodat ze op je andere apparaten komen; de ontwikkelaar kan ze niet zien.</p>
<p>Large Score opent alleen bestanden die je er zelf aan geeft.</p>
<p>Large Score Converter werkt op dezelfde manier: hij leest de pdf's die je hem geeft op je eigen Mac en zet de muziek in je eigen iCloud Drive. Eén keer per dag vraagt hij GitHub of er een nieuwe versie is, zo installeert hij updates vanzelf.</p>
<p>Deze website gebruikt geen cookies, geen analyse en geen trackers, en laadt niets van andere sites.</p>
<h2>Vragen</h2>
<p>Mail naar <a href="mailto:contact@kvds.media">contact@kvds.media</a>.</p>
"""

def mark_long_headings(html):
    """Adds class "long" to an h2 holding a word of 18 letters or more, so the CSS can
    shrink it to its column rather than break the word."""
    import re
    def mark(m):
        words = re.sub("<[^>]+>", "", m.group(2)).split()
        if words and max(len(w) for w in words) >= 18 and "class=" not in m.group(1):
            return f'<h2{m.group(1)} class="long">{m.group(2)}</h2>'
        return m.group(0)
    return re.sub(r"<h2([^>]*)>(.*?)</h2>", mark, html, flags=re.S)


PAGES = [
    ("en", "/", "/nl/", "Large Score: sheet music at your own size",
     "Large Score shows only your part of a piece of sheet music, at the size your eyes need, on iPad and Mac. Pages turn with a Bluetooth pedal.", HOME_EN),
    ("nl", "/nl/", "/", "Large Score: bladmuziek op je eigen grootte",
     "Large Score toont alleen je eigen partij van een muziekstuk, op de grootte die je ogen nodig hebben, op iPad en Mac. Omslaan met een bluetooth-pedaal.", HOME_NL),
    ("en", "/help/", "/nl/help/", "Help: Large Score",
     "Getting music onto the iPad, choosing your part and size, page-turn pedals, programmes, notes and checking converted music.", HELP_EN),
    ("nl", "/nl/help/", "/help/", "Hulp: Large Score",
     "Muziek op de iPad zetten, je partij en grootte kiezen, pedalen om om te slaan, programma's, notities en omgezette muziek nakijken.", HELP_NL),
    ("en", "/converter/", "/nl/converter/", "Large Score Converter",
     "Large Score Converter turns a PDF of printed music into MusicXML on a Mac, lets you check it against the PDF and sends it to the iPad.", CONV_EN),
    ("nl", "/nl/converter/", "/converter/", "Large Score Converter",
     "Large Score Converter zet een pdf van gedrukte muziek op een Mac om naar MusicXML, laat je ze met de pdf vergelijken en stuurt ze naar de iPad.", CONV_NL),
    ("en", "/privacy/", "/nl/privacy/", "Privacy: Large Score",
     "Large Score doesn't collect any information about you.", PRIV_EN),
    ("nl", "/nl/privacy/", "/privacy/", "Privacy: Large Score",
     "Large Score verzamelt geen gegevens over jou.", PRIV_NL),
]

for lang, path, other, title, desc, body in PAGES:
    body = "\n".join(("    " + l) if l.strip() else "" for l in body.strip("\n").split("\n"))
    target = os.path.join(OUT, path.strip("/"), "index.html")
    os.makedirs(os.path.dirname(target), exist_ok=True)
    with open(target, "w") as f:
        html = page(lang, path, other, title, desc, body, wide=path in ("/", "/nl/"))
        f.write(mark_long_headings(html))
    print("wrote", target)
