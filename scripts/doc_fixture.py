"""Writes the streams of formatted.doc and drawings.doc, Word 97-2003
documents.

formatted.doc holds one of each kind of formatting the reader supports: styles with a
heading, character formatting, a link, a footnote, bulleted, numbered and
restarted lists, a table with borders and shading, a PNG picture, a page
break, a header and a footer with the page number, and a second section
on a landscape page.

drawings.doc holds one of each kind of drawing: a floating picture, WMF and
EMF pictures, text boxes, shapes, a group, a shape drawn by hand, decorative
writing, and a text box in the header.

Layouts follow [MS-DOC]. Everything is written in one piece of 16-bit text
at FC 0x400 of the WordDocument stream, so the FC of a character is
0x400 + 2 * CP.
"""

import struct
import zlib

import metafile_fixture

TEXT_AT = 0x400
PAGE = 512

# Fonts, by index in the font table.
TIMES, SYMBOL, ARIAL, COURIER = range(4)
FONTS = ["Times New Roman", "Symbol", "Arial", "Courier New"]

# Styles, by number.
NORMAL, HEADING1, DEFAULT_FONT, QUOTE = 0, 1, 10, 15


def sprm(code, operand):
    return struct.pack("<H", code) + operand


def u8(code, value):
    return sprm(code, bytes([value]))


def u16(code, value):
    return sprm(code, struct.pack("<H", value & 0xFFFF))


def u32(code, value):
    return sprm(code, struct.pack("<I", value & 0xFFFFFFFF))


# Character changes.
BOLD = u8(0x0835, 1)
ITALIC = u8(0x0836, 1)
SPECIAL = u8(0x0855, 1)


def underline():
    return u8(0x2A3E, 1)


def color(rgb):
    return sprm(0x6870, bytes(rgb) + b"\0")


def size(half_points):
    return u16(0x4A43, half_points)


def font(index):
    return u16(0x4A4F, index) + u16(0x4A51, index)


def highlight(index):
    return u8(0x2A0C, index)


def picture_at(offset):
    return u32(0x6A03, offset)


OPPOSITE = 0x81
SUPERSCRIPT = u8(0x2A48, 1)
OLD_RED = u8(0x2A42, 6)
# Yellow, solid: the fill is the color in front.
OLD_SHADE = u16(0x4866, 7 | 1 << 10)


def symbol(font_index, code):
    return sprm(0x6A09, struct.pack("<HH", font_index, code))


# Paragraph changes.
def justify(value):
    return u8(0x2403, value) + u8(0x2461, value)


def before(twips):
    return u16(0xA413, twips)


def after(twips):
    return u16(0xA414, twips)


def outline(level):
    return u8(0x2640, level)


def list_use(number, level=0):
    return u16(0x460B, number) + u8(0x260A, level)


def indent(left, first):
    return u16(0x840F, left) + u16(0x845E, left) + u16(0x8411, first) + u16(0x8460, first)


IN_TABLE = u8(0x2416, 1)
ROW_END = u8(0x2417, 1)
KEEP_NEXT = u8(0x2406, 1)


def brc80(width=4, kind=1, ico=1):
    return bytes([width, kind, ico, 0])


def brc(rgb, width=8, kind=1):
    return bytes(rgb) + b"\0" + bytes([width, kind, 0, 0])


def shd(back):
    return struct.pack("<I", 0xFF000000) + bytes(back) + b"\0" + struct.pack("<H", 0)


def table_definition(edges, shaded_first, flags=(0, 0), modern=False):
    """A row: its cells, with their merges, borders and shading. A modern
    row has Word 2000 colors; the others have the 16 colors of Word 97."""
    count = len(edges) - 1
    body = bytes([count]) + b"".join(struct.pack("<h", edge) for edge in edges)
    # Cells of a modern row have no borders of their own: the row's show.
    cell = b"\xff" * 4 if modern else brc80()
    for index in range(count):
        body += struct.pack("<HH", flags[index], 0) + cell * 4
    operand = struct.pack("<H", len(body) + 1) + body
    if modern:
        shades = shd((0xFF, 0xFF, 0xFF)) + shd((0xE0, 0xF0, 0xFF))
        return (
            sprm(0xD608, operand)
            + sprm(0xD612, bytes([len(shades)]) + shades)
            + sprm(0xD613, bytes([48]) + brc((0x20, 0x60, 0xA0)) * 6)
            + u16(0x9407, (-400) & 0xFFFF)
        )
    shades = b"".join(
        struct.pack("<H", (16 << 5) if (shaded_first and index == 0) else 0)
        for index in range(count)
    )
    return (
        sprm(0xD608, operand)
        + sprm(0xD609, bytes([len(shades)]) + shades)
        + sprm(0xD605, bytes([24]) + brc80() * 6)
        + u16(0x9407, 400)
    )


class Story:
    """Text with its character runs and paragraphs, by CP."""

    def __init__(self):
        self.text = []
        self.runs = []  # (cp, end, chpx)
        self.paragraphs = []  # (cp, end, style, papx)
        self.fields = []  # (cp, kind byte, second byte)
        self.notes = []  # CPs of footnote references
        self.endnotes = []  # CPs of endnote references
        self._start = 0

    @property
    def cp(self):
        return len(self.text)

    def run(self, text, chpx=b""):
        start = self.cp
        self.text.extend(text)
        if text:
            self.runs.append((start, self.cp, chpx))

    def end(self, style=NORMAL, papx=b"", mark="\r", chpx=b""):
        self.run(mark, chpx)
        self.paragraphs.append((self._start, self.cp, style, papx))
        self._start = self.cp

    def field(self, code, result, chpx=b"", kind=88):
        self.fields.append((self.cp, 0x13, kind))
        self.run("\x13", SPECIAL)
        self.run(code)
        self.fields.append((self.cp, 0x14, 0xFF))
        self.run("\x14", SPECIAL)
        self.run(result, chpx)
        self.fields.append((self.cp, 0x15, 0x80))
        self.run("\x15", SPECIAL)

    def note(self, end=False):
        (self.endnotes if end else self.notes).append(self.cp)
        self.run("\x02", SPECIAL + u16(0x4A30, DEFAULT_FONT))


def main_story(picture_offset, bitmap_offset):
    story = Story()
    story.run("Formatted Word file")
    story.end(HEADING1)
    story.run("Plain, ")
    story.run("bold", BOLD)
    story.run(", ")
    story.run("italic", ITALIC)
    story.run(", ")
    story.run("underlined", underline())
    story.run(", ")
    story.run("red", color((0xC0, 0x10, 0x20)))
    story.run(", ")
    story.run("large Arial", size(32) + font(ARIAL))
    story.run(" and ")
    story.run("marked", highlight(7))
    story.run(".")
    story.note()
    story.end()
    story.run("Visit ")
    story.field(' HYPERLINK "https://example.com/doc" ', "the site", color((0, 0, 0xFF)) + underline())
    story.run(".")
    story.end()
    story.run("A quoted paragraph.")
    story.end(QUOTE)
    story.run("First bullet")
    story.end(papx=list_use(1))
    story.run("Nested bullet")
    story.end(papx=list_use(1, 1))
    story.run("Step one")
    story.end(papx=list_use(2))
    story.run("Step two")
    story.end(papx=list_use(2))
    story.run("Step five")
    story.end(papx=list_use(3))
    story.run("Small")
    story.run("2", SUPERSCRIPT)
    story.run(", ")
    story.run("old red", OLD_RED)
    story.run(", ")
    story.run("shaded", OLD_SHADE)
    story.run("\ttabbed\x0bnext line\x1ehyphen ")
    story.run("(", symbol(SYMBOL, 0xF0B7))
    story.end(papx=(
        sprm(0x6412, struct.pack("<hh", 360, 1)) + u8(0x2405, 1) + u8(0x2407, 0)
        + u16(0x845D, 720) + u16(0x442D, 16 << 5)
    ))
    story.run("Upright ")
    story.run("inside", u8(0x0836, OPPOSITE))
    story.run(" a quote, ")
    story.run("exactly", sprm(0x6412, b""))
    story.end(QUOTE, papx=sprm(0x6412, struct.pack("<hh", -300, 0)))
    story.run("Centered text")
    story.end(papx=justify(1) + before(240))
    for row, (first, second) in enumerate([("Name", "Value"), ("Pump", "240")]):
        story.run(first)
        story.end(papx=IN_TABLE, mark="\x07")
        story.run(second)
        story.end(papx=IN_TABLE, mark="\x07")
        story.end(papx=IN_TABLE + ROW_END + table_definition([0, 2880, 5760], row == 0), mark="\x07")
    story.run("Second table:")
    story.end()
    for first, second, flags in (("Tall", "A", (0x60, 0)), ("", "B", (0x20, 0)), ("Wide", "", (0x01, 0x02))):
        story.run(first)
        story.end(papx=IN_TABLE, mark="\x07")
        story.run(second)
        story.end(papx=IN_TABLE, mark="\x07")
        story.end(papx=IN_TABLE + ROW_END + table_definition([0, 2880, 5760], False, flags, True), mark="\x07")
    story.run("Picture: ")
    story.run("\x01", SPECIAL + picture_at(picture_offset))
    story.run(" Bitmap: ")
    story.run("\x01", SPECIAL + picture_at(bitmap_offset))
    story.end()
    story.run("Before the break\x0cAfter the break")
    story.end()
    story.run("End of section one")
    section_end = story.cp + 1
    story.end(mark="\x0c")
    story.run("Landscape ")
    story.run("section", u8(0x0835, OPPOSITE))
    story.end(HEADING1)
    story.run("Last paragraph")
    story.note(end=True)
    story.end()
    return story, section_end


def note_story(text):
    story = Story()
    story.run("\x02", SPECIAL + u16(0x4A30, DEFAULT_FONT))
    story.run(text)
    story.end()
    return story


def header_story():
    """Six empty stories of notes, then six for each section: even and odd
    headers, even and odd footers, first header and footer. The second
    section has only a header for its first page, and shows the others of
    the first section."""
    story = Story()
    starts = [0] * 8
    story.run("Header text")
    story.end(papx=justify(2))
    starts.extend([story.cp] * 2)
    story.run("Page ")
    story.field(" PAGE ", "1", kind=33)
    story.end(papx=justify(1))
    starts.extend([story.cp] * 7)
    story.run("First page header")
    story.end()
    starts.append(story.cp)
    return story, starts


def chpx_pages(runs, first_page):
    """CHPX FKPs and the PLC that finds them."""
    pages = []
    bounds = []
    index = 0
    while index < len(runs):
        page = bytearray(PAGE)
        chosen = []
        top = PAGE - 1
        while index + len(chosen) < len(runs):
            fc, end, chpx = runs[index + len(chosen)]
            below = (top - len(chpx) - 1) & ~1 if chpx else top
            count = len(chosen) + 1
            if 4 * (count + 1) + count > below:
                break
            offset = 0
            if chpx:
                top = below
                page[top] = len(chpx)
                page[top + 1 : top + 1 + len(chpx)] = chpx
                offset = top // 2
            chosen.append((fc, end, offset))
        count = len(chosen)
        for i, (fc, _end, offset) in enumerate(chosen):
            struct.pack_into("<I", page, i * 4, fc)
            page[(count + 1) * 4 + i] = offset
        struct.pack_into("<I", page, count * 4, chosen[-1][1])
        page[PAGE - 1] = count
        pages.append(bytes(page))
        bounds.append((chosen[0][0], chosen[-1][1]))
        index += count
    return pages, plc_of_pages(bounds, first_page)


def papx_pages(paragraphs, first_page):
    pages = []
    bounds = []
    index = 0
    while index < len(paragraphs):
        page = bytearray(PAGE)
        chosen = []
        top = PAGE - 1
        while index + len(chosen) < len(paragraphs):
            fc, end, style, papx = paragraphs[index + len(chosen)]
            body = struct.pack("<H", style) + papx
            stored = (b"\0" + bytes([len(body) // 2]) if len(body) % 2 == 0
                      else bytes([(len(body) + 1) // 2])) + body
            below = (top - len(stored)) & ~1
            count = len(chosen) + 1
            if 4 * (count + 1) + 13 * count > below:
                break
            top = below
            page[top : top + len(stored)] = stored
            chosen.append((fc, end, top // 2))
        count = len(chosen)
        for i, (fc, _end, offset) in enumerate(chosen):
            struct.pack_into("<I", page, i * 4, fc)
            page[(count + 1) * 4 + i * 13] = offset
        struct.pack_into("<I", page, count * 4, chosen[-1][1])
        page[PAGE - 1] = count
        pages.append(bytes(page))
        bounds.append((chosen[0][0], chosen[-1][1]))
        index += count
    return pages, plc_of_pages(bounds, first_page)


def plc_of_pages(bounds, first_page):
    fcs = [start for start, _ in bounds] + [bounds[-1][1]]
    return (b"".join(struct.pack("<I", fc) for fc in fcs)
            + b"".join(struct.pack("<I", first_page + i) for i in range(len(bounds))))


def plc(cps, entries=()):
    return b"".join(struct.pack("<i", cp) for cp in cps) + b"".join(entries)


def style(istd, sti, kind, base, name, papx=None, chpx=b"", following=NORMAL):
    upx = []
    if kind == 1:
        upx.append(struct.pack("<H", istd) + (papx or b""))
    upx.append(chpx)
    body = struct.pack("<HHHHH", sti, kind | base << 4, len(upx) | following << 4, 0, 0)
    body += struct.pack("<H", len(name)) + name.encode("utf-16le") + b"\0\0"
    for part in upx:
        body += struct.pack("<H", len(part)) + part
        if len(part) % 2:
            body += b"\0"
    if len(body) % 2:
        body += b"\0"
    return struct.pack("<H", len(body)) + body


def stylesheet():
    slots = [b"\0\0"] * 16
    slots[NORMAL] = style(NORMAL, 0, 1, 0xFFF, "Normal", chpx=size(22))
    slots[HEADING1] = style(
        HEADING1, 1, 1, NORMAL, "heading 1",
        papx=outline(0) + before(240) + after(120) + KEEP_NEXT,
        chpx=BOLD + size(32) + font(ARIAL),
    )
    slots[DEFAULT_FONT] = style(DEFAULT_FONT, 65, 2, 0xFFF, "Default Paragraph Font")
    slots[QUOTE] = style(QUOTE, 0xFFE, 1, NORMAL, "Quote", papx=indent(720, 0), chpx=ITALIC)
    head = struct.pack("<HHHHHH", len(slots), 10, 1, 91, 15, 0) + struct.pack("<HHH", TIMES, TIMES, TIMES)
    return struct.pack("<H", len(head)) + head + b"".join(slots)


def font_table():
    body = b""
    for name in FONTS:
        entry = bytes([0x16]) + struct.pack("<H", 400) + bytes([2 if name == "Symbol" else 0, 0])
        entry += bytes(10) + bytes(24) + name.encode("utf-16le") + b"\0\0"
        body += bytes([len(entry)]) + entry
    return struct.pack("<HH", len(FONTS), 0) + body


def level(start, nfc, text, papx, chpx=b""):
    numbers = bytes([i + 1 for i, ch in enumerate(text) if ord(ch) < 9][:9]).ljust(9, b"\0")
    head = struct.pack("<iBB", start, nfc, 0) + numbers + bytes([0]) + struct.pack("<iI", 0, 0)
    head += bytes([len(chpx), len(papx), 0, 0])
    return head + papx + chpx + struct.pack("<H", len(text)) + text.encode("utf-16le")


def lists():
    """Two lists, bullets and numbers, then the uses of them: the third
    starts the numbered list again at five."""
    def lstf(lsid):
        return struct.pack("<iI", lsid, 0) + struct.pack("<H", 0xFFF) * 9 + bytes([0, 0])

    table = struct.pack("<H", 2) + lstf(101) + lstf(202)
    levels = b""
    for depth in range(9):
        levels += level(1, 23, "\uf0b7", indent(720 * (depth + 1), -360), font(SYMBOL))
    for depth in range(9):
        levels += level(1, 0 if depth == 0 else 4, chr(depth) + ".", indent(720 * (depth + 1), -360))

    def lfo(lsid, changes):
        return struct.pack("<iIIBBBB", lsid, 0, 0, changes, 0, 0, 0)

    uses = struct.pack("<I", 3) + lfo(101, 0) + lfo(202, 0) + lfo(202, 1)
    uses += struct.pack("<I", 0) * 2
    uses += struct.pack("<I", 0) + struct.pack("<iI", 5, 0x10)
    return table, levels, uses


def png(width, height):
    raw = b"".join(b"\0" + bytes((40, 120 + y * 3, 200)) * width for y in range(height))

    def chunk(kind, data):
        body = kind + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body))

    return (b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))


def record(version, instance, kind, body):
    return struct.pack("<HHI", version | instance << 4, kind, len(body)) + body


def picture(width_twips, height_twips):
    image = png(48, 32)
    blip = record(0, 0x6E0, 0xF01E, bytes(16) + b"\xff" + image)
    entry = record(2, 6, 0xF007, bytes([6, 6]) + bytes(16) + struct.pack("<HIIIBBBB", 0xFF, len(blip), 1, 0, 0, 0, 0, 0) + blip)
    shape = record(2, 75, 0xF00A, struct.pack("<II", 1025, 0xA00))
    options = record(3, 1, 0xF00B, struct.pack("<HI", 0x4104, 1))
    container = record(0xF, 0, 0xF004, shape + options)
    header = bytearray(0x44)
    total = 0x44 + len(container) + len(entry)
    struct.pack_into("<IHH", header, 0, total, 0x44, 0x64)
    struct.pack_into("<HHHH", header, 28, width_twips, height_twips, 1000, 1000)
    return bytes(header) + container + entry


def bitmap_picture(width_twips, height_twips):
    """A 4 by 2 bitmap, named, as a picture file of its own."""
    width, height = 4, 2
    rows = b"".join(bytes((0, 0x80, 0xFF) * width) for _ in range(height))
    dib = struct.pack("<IiiHHIIiiII", 40, width, height, 1, 24, 0, len(rows), 2835, 2835, 0, 0) + rows
    blip = record(0, 0x7A8, 0xF01F, bytes(16) + b"\xff" + dib)
    entry = record(2, 7, 0xF007, bytes([7, 7]) + bytes(16) + struct.pack("<HIIIBBBB", 0xFF, len(blip), 1, 0, 0, 0, 0, 0) + blip)
    shape = record(2, 75, 0xF00A, struct.pack("<II", 1026, 0xA00))
    options = record(3, 1, 0xF00B, struct.pack("<HI", 0x4104, 1))
    container = record(0xF, 0, 0xF004, shape + options)
    name = b"\x04blue"
    header = bytearray(0x44)
    total = 0x44 + len(name) + len(container) + len(entry)
    struct.pack_into("<IHH", header, 0, total, 0x44, 0x66)
    struct.pack_into("<HHHH", header, 28, width_twips, height_twips, 1000, 1000)
    return bytes(header) + name + container + entry


def metafile_blip(kind, data, width_emu, height_emu, bounds):
    """A WMF or EMF picture as documents store it: zipped, without the header
    of a WMF file."""
    packed = zlib.compress(data)
    instance, code = {"wmf": (0x216, 0xF01B), "emf": (0x3D4, 0xF01A)}[kind]
    head = struct.pack("<I4iiiIBB", len(data), *bounds, width_emu, height_emu, len(packed), 0, 0xFE)
    return record(0, instance, code, bytes(16) + head + packed)


def store_entry(blip, kind, stored_at=None):
    """An entry of the pictures' store, with its picture, or with the place
    of it in the stream of the text."""
    head = bytes([kind, kind]) + bytes(16)
    head += struct.pack("<HIIIBBBB", 0xFF, len(blip), 1, stored_at or 0, 0, 0, 0, 0)
    return record(2, kind, 0xF007, head + (b"" if stored_at else blip))


def metafile_picture(kind, data, width_twips, height_twips, bounds):
    """A metafile in the text."""
    blip = metafile_blip(kind, data, width_twips * 635, height_twips * 635, bounds)
    entry = store_entry(blip, 3 if kind == "wmf" else 2)
    container = record(0xF, 0, 0xF004, record(2, 75, 0xF00A, struct.pack("<II", 1027, 0xA00))
                       + record(3, 1, 0xF00B, struct.pack("<HI", 0x4104, 1)))
    header = bytearray(0x44)
    struct.pack_into("<IHH", header, 0, 0x44 + len(container) + len(entry), 0x44, 0x64)
    struct.pack_into("<HHHH", header, 28, width_twips, height_twips, 1000, 1000)
    return bytes(header) + container + entry


class Headless(bytes):
    """A list in options whose stated size leaves out its head, as Office
    writes some of them."""


def options(values, kind=0xF00B):
    """Options of a shape: numbers, or bytes for those that need more room."""
    fixed = extra = b""
    for code, value in sorted(values.items()):
        if isinstance(value, bytes):
            fixed += struct.pack("<HI", code | 0x8000, len(value) - (6 if isinstance(value, Headless) else 0))
            extra += value
        else:
            fixed += struct.pack("<HI", code, value & 0xFFFFFFFF)
    return record(3, len(values), kind, fixed + extra)


def shape(number, kind, values, flags=0xA00, box=None, place=None, word=None):
    body = record(2, kind, 0xF00A, struct.pack("<II", number, flags)) + options(values)
    if word:
        body += options(word, 0xF122)
    if place:
        body += record(0, 0, 0xF00F, struct.pack("<4i", *place))
    if box:
        body += record(0, 0, 0xF00D, struct.pack("<HH", 0, box))
    return record(0xF, 0, 0xF004, body)


def group(number, space, members):
    own = (record(1, 0, 0xF009, struct.pack("<4i", *space))
           + record(2, 0, 0xF00A, struct.pack("<II", number, 0x201)))
    return record(0xF, 0, 0xF003, record(0xF, 0, 0xF004, own) + b"".join(members))


def points(values, size=0xFFF0):
    return struct.pack("<HHH", len(values), len(values), size) + b"".join(struct.pack("<hh", *value) for value in values)


FILLED, UNFILLED = 0x00100010, 0x00100000
UNLINED = 0x00080000


def anchor(number, box, wrap=2, across=2, down=2, below=False):
    """Where a shape stands: its box in twips, from the column and the
    paragraph unless told otherwise."""
    flags = across << 1 | down << 3 | wrap << 5 | (0x4000 if below else 0)
    return struct.pack("<I4iHI", number, *box, flags, 0)


class Drawings:
    """The drawings of drawings.doc, and where they are anchored."""

    def __init__(self):
        self.story = Story()
        self.anchors = []
        self.boxes = ["Rainwater first\rA text box with two paragraphs.\r", "In a group\r"]
        self.header_boxes = ["Header box\r"]
        rgb = metafile_fixture.rgb
        story = self.story
        wmf = metafile_fixture.table_wmf()
        emf = metafile_fixture.chart_emf()
        table = metafile_picture("wmf", wmf, 3000, 1200, (0, 0, 300, 120))
        chart = metafile_picture("emf", emf, 4000, 2400, (0, 0, 400, 240))
        self.data = table + chart

        story.run("Drawings in Word")
        story.end(HEADING1)
        self.anchor(1026, (0, 0, 1440, 960), wrap=1)
        story.run("Text after a floating picture.")
        story.end(papx=after(120))
        story.run("Spreadsheet: ")
        story.run("\x01", SPECIAL + picture_at(0))
        story.end(papx=after(120))
        story.run("Chart: ")
        story.run("\x01", SPECIAL + picture_at(len(table)))
        story.end(papx=after(120))
        self.anchor(1027, (4600, 0, 8600, 1100), wrap=3)
        self.anchor(1028, (0, 0, 1800, 1100), wrap=3, below=True)
        story.run("Behind this text is an ellipse.")
        story.end(papx=after(1000))
        self.anchor(1029, (0, 0, 4000, 1000), wrap=1)
        self.anchor(1034, (0, 1500, 1200, 2500), wrap=3)
        self.anchor(1035, (1600, 1500, 4600, 2200), wrap=3)
        self.anchor(1036, (5000, 1900, 8000, 1900), wrap=3)
        story.run("Shapes in a group, by hand and as writing.")
        # One that was deleted, one that is not there and one without a size.
        self.anchor(1037, (0, 0, 900, 900))
        self.anchor(4000, (0, 0, 900, 900))
        self.anchor(1028, (0, 0, 0, 0))
        story.end(papx=after(1400))
        story.run("Last paragraph")
        story.end()

        self.pictures = png(48, 32)
        words = "Clean water\0".encode("utf-16le")
        hand = points([(0, 21600), (10800, 0), (21600, 21600), (16000, 30000), (5600, 30000), (0, 21600)])
        steps = struct.pack("<HHH5H", 5, 5, 2, 0x4000, 0x0002, 0x2001, 0x6000, 0x8000)
        self.shapes = [
            shape(1026, 75, {0x4104: 1, 0x0100: 0x2000}, word={0x038F: 2, 0x0390: 2}),
            shape(1027, 202, {0x0181: rgb(0xFF, 0xF4, 0xD6), 0x01BF: FILLED, 0x01C0: metafile_fixture.GOLD,
                              0x01CB: 19050, 0x0087: 1}, box=1),
            shape(1028, 3, {0x0181: metafile_fixture.PALE, 0x0182: 0x8000, 0x01BF: FILLED, 0x01FF: UNLINED}),
            group(1029, (1000, 1000, 5000, 2000), [
                shape(1030, 2, {0x0181: metafile_fixture.GREEN, 0x0147: 5400}, box=2, place=(1000, 1000, 2600, 2000)),
                shape(1031, 13, {0x0180: 7, 0x0181: metafile_fixture.BLUE, 0x0183: WHITE, 0x018C: 100},
                      place=(2800, 1200, 3800, 1800)),
                shape(1032, 4, {0x0004: 90 << 16, 0x0181: metafile_fixture.GOLD}, place=(4000, 1000, 5000, 2000)),
            ]),
            shape(1034, 0, {0x0143: 30000, 0x0145: hand, 0x0146: steps, 0x0181: metafile_fixture.BLUE}),
            shape(1035, 136, {0x00C0: words, 0x00C3: 24 << 16, 0x0181: metafile_fixture.GREEN,
                              0x01BF: FILLED, 0x01FF: UNLINED}),
            shape(1036, 20, {0x01C0: rgb(0xC0, 0x10, 0x20), 0x01CB: 25400, 0x01CE: 6, 0x01D0: 4, 0x01D1: 1}),
            shape(1037, 1, {0x0181: 0}, flags=0xA08),
        ]
        self.header = [
            shape(2050, 202, {0x01BF: UNFILLED, 0x01C0: metafile_fixture.BLUE}, box=1),
        ]

    def anchor(self, number, box, **place):
        self.anchors.append((self.story.cp, anchor(number, box, **place)))
        self.story.run("\x08", SPECIAL)

    def headers(self):
        """Six empty stories of notes, then the header, which is a text box
        at the right of the margin."""
        story = Story()
        self.header_anchors = [(0, anchor(2050, (6000, 0, 9000, 500), wrap=3, across=0))]
        story.run("\x08", SPECIAL)
        story.run("Header text")
        story.end()
        return story, [0] * 8 + [story.cp] * 4

    def stored(self, picture_at):
        """The shared pictures and the shapes, for a picture at picture_at in
        the stream of the text."""
        blip = self.blip()
        shared = record(0xF, 0, 0xF000, record(0, 0, 0xF006, struct.pack("<IIII", 4096, 1, 12, 2))
                        + record(0xF, 1, 0xF001, store_entry(blip, 6, picture_at)))

        def drawing(number, shapes):
            page = record(0xF, 0, 0xF004, record(1, 0, 0xF009, bytes(16))
                          + record(2, 0, 0xF00A, struct.pack("<II", number, 5)))
            return record(0xF, 0, 0xF002, record(0, 1, 0xF008, struct.pack("<II", len(shapes) + 1, number + 20))
                          + record(0xF, 0, 0xF003, page + b"".join(shapes)))

        return shared + b"\0" + drawing(1024, self.shapes) + b"\1" + drawing(2048, self.header)

    def blip(self):
        return record(0, 0x6E0, 0xF01E, bytes(16) + b"\xff" + self.pictures)


WHITE = metafile_fixture.WHITE


def write(damaged=False):
    """The WordDocument, 1Table and Data streams of formatted.doc. A damaged
    file has lists whose levels are cut off, so only its text can be read."""
    data = picture(1440, 960)
    bitmap_at = len(data)
    data += bitmap_picture(960, 480)
    main, section_end = main_story(0, bitmap_at)
    word, table = document(main, header_story(), section_end, note_story(" A footnote."),
                           note_story(" An endnote."), damaged=damaged)
    return word, table, data


def write_drawings():
    """The WordDocument, 1Table and Data streams of drawings.doc."""
    drawings = Drawings()
    word, table = document(drawings.story, drawings.headers(), drawings=drawings)
    return word, table, drawings.data


def document(main, header, section_end=None, notes=None, endnotes=None, damaged=False, drawings=None):
    headers, header_starts = header
    notes, endnotes = notes or Story(), endnotes or Story()

    ccp_text, ccp_note = main.cp, notes.cp + bool(notes.cp)
    note_start = ccp_text
    header_start = ccp_text + ccp_note
    ccp_header = headers.cp + 1
    endnote_start = header_start + ccp_header
    ccp_endnote = endnotes.cp + bool(endnotes.cp)
    boxes = drawings.boxes if drawings else []
    header_boxes = drawings.header_boxes if drawings else []

    def closed(story):
        return "".join(story.text) + "\r" * bool(story.cp)

    def closed_boxes(texts):
        return "".join(texts) + "\r" * bool(texts)

    text = ("".join(main.text) + closed(notes) + closed(headers) + closed(endnotes)
            + closed_boxes(boxes) + closed_boxes(header_boxes) + "\r")
    total = len(text)

    def fc(cp):
        return TEXT_AT + 2 * cp

    runs = []
    paragraphs = []
    for story, start in ((main, 0), (notes, note_start), (headers, header_start),
                         (endnotes, endnote_start)):
        runs += [(fc(start + a), fc(start + b), chpx) for a, b, chpx in story.runs]
        paragraphs += [(fc(start + a), fc(start + b), s, p) for a, b, s, p in story.paragraphs]
    # Characters no story names: the ends of the notes and headers.
    covered = sorted(runs)
    filled = []
    at = fc(0)
    for start, end, chpx in covered:
        if start > at:
            filled.append((at, start, b""))
        filled.append((start, end, chpx))
        at = end
    if at < fc(total):
        filled.append((at, fc(total), b""))
    paragraph_runs = []
    at = fc(0)
    for start, end, s, p in sorted(paragraphs):
        if start > at:
            paragraph_runs.append((at, start, NORMAL, b""))
        paragraph_runs.append((start, end, s, p))
        at = end
    if at < fc(total):
        paragraph_runs.append((at, fc(total), NORMAL, b""))

    text_bytes = text.encode("utf-16le")
    first_page = (TEXT_AT + len(text_bytes) + PAGE - 1) // PAGE
    chpx, chpx_plc = chpx_pages(filled, first_page)
    papx, papx_plc = papx_pages(paragraph_runs, first_page + len(chpx))

    sepx_at = (first_page + len(chpx) + len(papx)) * PAGE
    landscape = (u16(0xB01F, 15840) + u16(0xB020, 12240) + u8(0x3009, 2) + u8(0x301D, 2)
                 + u8(0x300A, 1) + u8(0x3011, 1) + u16(0x501C, 1) + u8(0x300E, 1)
                 + u16(0x9023, 1080))
    first_sepx = u16(0xB021, 1440) + u16(0xB022, 1440)
    sepx = struct.pack("<H", len(first_sepx)) + first_sepx
    second_at = sepx_at + len(sepx)
    sepx += struct.pack("<H", len(landscape)) + landscape

    word = bytearray(TEXT_AT)
    word += text_bytes
    word += bytes(first_page * PAGE - len(word))
    for page in chpx + papx:
        word += page
    word += sepx
    blip_at = len(word)
    if drawings:
        word += drawings.blip()
    word += bytes((-len(word)) % PAGE)

    table = bytearray()
    places = {}

    def put(index, payload):
        if not payload:
            return
        places[index] = (len(table), len(payload))
        table.extend(payload)
        if len(table) % 2:
            table.append(0)

    list_table, levels, uses = lists()
    if damaged:
        levels = levels[:10]
    put(1, stylesheet())
    if main.notes:
        put(2, plc(main.notes + [ccp_text], [struct.pack("<H", 1)] * len(main.notes)))
        put(3, plc([0, notes.cp, ccp_note]))
    if main.endnotes:
        put(46, plc(main.endnotes + [ccp_text], [struct.pack("<H", 1)] * len(main.endnotes)))
        put(47, plc([0, endnotes.cp, ccp_endnote]))
    sections = [struct.pack("<HIHI", 0, at, 0, 0xFFFFFFFF) for at in (sepx_at, second_at)]
    if section_end:
        put(6, plc([0, section_end, ccp_text], sections))
    else:
        put(6, plc([0, ccp_text], sections[:1]))
    put(11, plc(header_starts + [headers.cp, ccp_header]))
    put(12, chpx_plc)
    put(13, papx_plc)
    put(15, font_table())

    def field_plc(story, guard):
        return plc([cp for cp, _, _ in story.fields] + [guard],
                   [bytes([kind, second]) for _, kind, second in story.fields])

    put(16, field_plc(main, ccp_text))
    put(17, field_plc(headers, ccp_header))
    dop = bytearray(500)
    struct.pack_into("<H", dop, 10, 720)
    put(31, bytes(dop))
    clx = bytearray([2]) + struct.pack("<I", 16) + struct.pack("<ii", 0, total)
    clx += struct.pack("<HIH", 0, TEXT_AT, 0)
    put(33, bytes(clx))
    put(74, uses)
    if drawings:
        def box_plc(texts):
            ends = [0]
            for text in texts:
                ends.append(ends[-1] + len(text))
            return plc(ends + [ends[-1] + 1], [bytes(22)] * (len(texts) + 1))

        for index, anchors, end in ((40, drawings.anchors, ccp_text), (41, drawings.header_anchors, ccp_header)):
            put(index, plc([cp for cp, _ in anchors] + [end], [entry for _, entry in anchors]))
        put(50, drawings.stored(blip_at))
        put(56, box_plc(boxes))
        put(58, box_plc(header_boxes))
    # The levels follow the list table, past its stated length, at the end.
    places[73] = (len(table), len(list_table))
    table.extend(list_table + levels)

    header = bytearray(1024)
    struct.pack_into("<HH", header, 0, 0xA5EC, 0x00C1)
    struct.pack_into("<H", header, 6, 0x0409)
    struct.pack_into("<HH", header, 0x0A, 0x1200, 0x00BF)
    struct.pack_into("<H", header, 32, 14)
    struct.pack_into("<H", header, 62, 22)
    struct.pack_into("<I", header, 64, len(word))
    struct.pack_into("<iii", header, 76, ccp_text, ccp_note, ccp_header)
    struct.pack_into("<iii", header, 96, ccp_endnote, len(closed_boxes(boxes)), len(closed_boxes(header_boxes)))
    # Fast-saved formatting: none, which 0xFFFFF says.
    for index in (11, 14, 17):
        struct.pack_into("<I", header, 64 + index * 4, 0xFFFFF)
    struct.pack_into("<H", header, 152, 0x5D)
    places[0] = places[1]
    for index, (at, length) in places.items():
        struct.pack_into("<II", header, 154 + index * 8, at, length)
    word[:TEXT_AT] = header[:TEXT_AT]
    return bytes(word), bytes(table)
