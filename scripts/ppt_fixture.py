"""Writes the streams of sample.ppt, a PowerPoint 97-2003 presentation.

It has a title slide with a title master and a shaded background; a slide with
bulleted and numbered lists, formatted text, links, a footer and the slide
number; a slide with shapes, a group, a table, pictures and decorative
writing; and a slide with colors of its own. The file was saved twice: the
first edit has another title, which the second one replaces.

Layouts follow [MS-PPT] and [MS-ODRAW]. Places are in 1/576 inch.
"""

import struct

import metafile_fixture
from doc_fixture import (FILLED, Headless, UNFILLED, UNLINED, metafile_blip, options, png, points,
                         record, store_entry)

WIDTH, HEIGHT = 5760, 4320
TITLE, BODY, OTHER, CENTER_BODY, CENTER_TITLE = 0, 1, 4, 5, 6
MAIN, TITLES = 0x80000000, 0x80000001

ARIAL, WINGDINGS, GEORGIA = range(3)
FONTS = ["Arial", "Wingdings", "Georgia"]

# Background, text, shadow, title, fill and three accents.
BLUE = ["ffffff", "1f2937", "9ca3af", "1e3a8a", "2563eb", "f59e0b", "0369a1", "7c3aed"]
DARK = ["111827", "f9fafb", "4b5563", "fbbf24", "10b981", "f43f5e", "38bdf8", "c084fc"]

BACKGROUND, TEXT, _SHADOW, HEADING, FILL, ACCENT = [n | 0x08000000 for n in range(6)]


def box(kind, *parts, instance=0):
    return record(0xF, instance, kind, b"".join(parts))


def atom(kind, body=b"", instance=0, version=0):
    return record(version, instance, kind, body)


def string(text, instance=0):
    return atom(0x0FBA, text.encode("utf-16le"), instance)


def rgb(digits):
    return bytes.fromhex(digits)


# Text ---------------------------------------------------------------------

def paragraph(bullet=None, char=None, font=None, color=None, size=None, align=None, line=None,
              before=None, after=None, margin=None, indent=None, right_to_left=None):
    """The settings of a paragraph. Colors are bytes: red, green, blue, index."""
    masks, flags, fields = 0, 0, b""
    if bullet is not None:
        masks |= 1
        flags |= int(bullet)
    for bit, value in ((1, font), (2, color), (3, size)):
        if value is not None:
            masks |= 1 << bit
            flags |= 1 << bit
    if masks:
        fields += struct.pack("<H", flags)
    for bit, value, code in ((7, char, "H"), (4, font, "H"), (6, size, "h"), (5, color, "4s"),
                             (11, align, "H"), (12, line, "h"), (13, before, "h"), (14, after, "h"),
                             (8, margin, "h"), (10, indent, "h"), (21, right_to_left, "H")):
        if value is not None:
            masks |= 1 << bit
            fields += struct.pack("<" + code, value)
    return struct.pack("<I", masks) + fields


def characters(bold=None, italic=None, underline=None, font=None, size=None, color=None, position=None,
               group=None):
    masks, flags, fields = 0, 0, b""
    for bit, value in ((0, bold), (1, italic), (2, underline)):
        if value is not None:
            masks |= 1 << bit
            flags |= int(value) << bit
    if group is not None:
        masks |= 0xF << 10
        flags |= group << 10
    if masks:
        fields += struct.pack("<H", flags)
    for bit, value, code in ((16, font, "H"), (17, size, "H"), (18, color, "4s"), (19, position, "h")):
        if value is not None:
            masks |= 1 << bit
            fields += struct.pack("<" + code, value)
    return struct.pack("<I", masks) + fields


def scheme(index):
    return bytes((0, 0, 0, index))


def own(digits):
    return rgb(digits) + b"\xfe"


def text(kind, value, paragraphs=(), runs=(), narrow=False, extra=b""):
    """A text with its settings: (length, level, settings) and (length,
    settings); the last ones reach to the end."""
    end = len(value) + 1
    data = atom(0x0F9F, struct.pack("<I", kind))
    data += atom(0x0FA8, value.encode("latin-1")) if narrow else atom(0x0FA0, value.encode("utf-16le"))
    if paragraphs or runs:
        style = b""
        left = end
        for length, level, settings in paragraphs or [(end, 0, paragraph())]:
            length = length or left
            left -= length
            style += struct.pack("<IH", length, level) + settings
        assert left == 0, (value, left)
        left = end
        for length, settings in runs or [(end, characters())]:
            length = length or left
            left -= length
            style += struct.pack("<I", length) + settings
        assert left == 0, (value, left)
        data += atom(0x0FA1, style)
    return data + extra


def link(number, start, end):
    return click(number) + atom(0x0FDF, struct.pack("<II", start, end))


def click(number=0, action=4, jump=0, kind=8):
    return box(0x0FF2, atom(0x0FF3, struct.pack("<IIBBBBB3x", 0, number, action, 0, jump, 0, kind)))


def master_style(kind, levels):
    data = struct.pack("<H", len(levels))
    for i, (pf, cf) in enumerate(levels):
        data += (struct.pack("<H", i) if kind >= 5 else b"") + pf + cf
    return atom(0x0FA3, data, kind)


# Shapes -------------------------------------------------------------------

def shape(number, kind, values, place=None, child=None, content=None, data=b"", flags=0xA00, more=None):
    """place: left, top, width and height; more: settings in a record of their own."""
    body = record(2, kind, 0xF00A, struct.pack("<II", number, flags)) + options(values)
    if more:
        body += options(more, 0xF122)
    if child:
        body += record(0, 0, 0xF00F, struct.pack("<4i", child[0], child[1], child[0] + child[2], child[1] + child[3]))
    if place:
        left, top, width, height = place
        body += record(0, 0, 0xF010, struct.pack("<4h", top, left, left + width, top + height))
    if data:
        body += record(0xF, 0, 0xF011, data)
    if content is not None:
        body += record(0xF, 0, 0xF00D, content)
    return record(0xF, 0, 0xF004, body)


def group(number, place, space, members):
    left, top, width, height = place
    head = (record(1, 0, 0xF009, struct.pack("<4i", space[0], space[1], space[0] + space[2], space[1] + space[3]))
            + record(2, 0, 0xF00A, struct.pack("<II", number, 0x201))
            + record(0, 0, 0xF010, struct.pack("<4h", top, left, left + width, top + height)))
    return record(0xF, 0, 0xF003, record(0xF, 0, 0xF004, head) + b"".join(members))


def placeholder(kind, position=0):
    return atom(0x0BC3, struct.pack("<iBBH", position, kind, 0, 0))


def drawing(number, shapes, background):
    """The first shape stands for the slide; the background comes last."""
    first = record(0xF, 0, 0xF004, record(1, 0, 0xF009, bytes(16))
                   + record(2, 0, 0xF00A, struct.pack("<II", number << 10, 5)))
    back = shape((number << 10) + 1, 1, background, flags=0xC00)
    body = (record(0, number, 0xF008, struct.pack("<II", len(shapes) + 2, (number << 10) + 99))
            + record(0xF, 0, 0xF003, first + b"".join(shapes)) + back)
    return box(0x040C, record(0xF, 0, 0xF002, body))


def colors(values, instance=1):
    return atom(0x07F0, b"".join(rgb(value) + b"\0" for value in values), instance)


def sheet_atom(layout, master, flags):
    return atom(0x03EF, struct.pack("<I8xIIHH", layout, master, 0, flags, 0), version=2)


PLAIN = {0x181: BACKGROUND, 0x1BF: FILLED, 0x1FF: UNLINED}
NO_FRAME = {0x1BF: UNFILLED, 0x1FF: UNLINED}


def field(kind):
    """A text that stands for something else."""
    extra = atom(kind, struct.pack("<I", 0) + (b"" if kind != 0x0FF7 else bytes(4)))
    return text(OTHER, "*", [(None, 0, paragraph(align=1))], [(None, characters(size=14))], extra=extra)


def main_master():
    levels = [
        (paragraph(True, 0x2022, None, scheme(5), 100, 0, 100, 20, 0, 216, 0),
         characters(False, False, False, ARIAL, 32, scheme(1))),
        (paragraph(char=0x2013, margin=468, indent=288), characters(size=28)),
        (paragraph(char=0x2022, margin=720, indent=576), characters(size=24)),
    ]
    title = [(paragraph(False, align=1, line=90), characters(True, font=GEORGIA, size=44, color=scheme(3)))]
    shapes = [
        shape(0x402, 1, {**NO_FRAME, 0x87: 1}, (288, 173, 5184, 720), content=text(TITLE, "Click to edit"),
              data=placeholder(1)),
        shape(0x403, 1, {**NO_FRAME, 0x81: 91440}, (288, 1008, 5184, 2851), content=text(BODY, "Click to edit"),
              data=placeholder(2, 1)),
        shape(0x404, 1, NO_FRAME, (288, 3936, 1344, 300), content=field(0x0FF8), data=placeholder(7, 2)),
        shape(0x405, 1, NO_FRAME, (1968, 3936, 1824, 300), content=field(0x0FFA), data=placeholder(9, 3)),
        shape(0x406, 1, NO_FRAME, (4128, 3936, 1344, 300), content=field(0x0FD8), data=placeholder(8, 4)),
        # A bar at the top of every slide.
        shape(0x407, 1, {0x181: FILL, 0x1BF: FILLED, 0x1FF: UNLINED}, (0, 0, WIDTH, 96)),
    ]
    return box(0x03F8, sheet_atom(1, 0, 0),
               colors(DARK, 6), colors(BLUE, 6),
               master_style(TITLE, title), master_style(BODY, levels),
               master_style(OTHER, [(paragraph(), characters(size=18))]),
               master_style(CENTER_BODY, [(paragraph(False, align=1, margin=0), characters())]),
               drawing(1, shapes, PLAIN), colors(BLUE))


def title_master():
    shapes = [
        shape(0x802, 1, {**NO_FRAME, 0x87: 1}, (432, 1342, 4896, 926), content=text(CENTER_TITLE, "Click to edit"),
              data=placeholder(3)),
        shape(0x803, 1, NO_FRAME, (864, 2448, 4032, 1104), content=text(CENTER_BODY, "Click to edit"),
              data=placeholder(4, 1)),
        shape(0x804, 3, {0x181: ACCENT, 0x1BF: FILLED, 0x1FF: UNLINED}, (2700, 720, 360, 360)),
    ]
    # From the fill color to a darker one, downwards.
    shade = {0x180: 7, 0x181: 0x00FFE8D8, 0x183: BACKGROUND, 0x18B: 0, 0x18C: 100, 0x1BF: FILLED, 0x1FF: UNLINED}
    return box(0x03EE, sheet_atom(0, MAIN, 2), drawing(2, shapes, shade), colors(BLUE))


def slide(number, layout, master, flags, shapes, background=None, own_colors=None, more=b""):
    return box(0x03EE, sheet_atom(layout, master, flags), more,
               drawing(number, shapes, background or PLAIN), colors(own_colors or BLUE))


def title_slide(title):
    return slide(3, 0, TITLES, 7, [
        shape(0xC02, 1, {0x301: 0x802}, (432, 1342, 4896, 926), data=placeholder(15),
              content=text(CENTER_TITLE, title)),
        shape(0xC03, 1, {0x301: 0x803}, (864, 2448, 4032, 1104), data=placeholder(16, 1),
              content=text(CENTER_BODY, "A presentation of PowerPoint 97\x0bSecond line", narrow=True)),
    ])


LISTS = "Collect the rain\rClean the gutters\rTwice a year\rFirst flush\rFilter\rStore \u2013 1,000 litres"
# The arrow is a character of Wingdings, in the area programs keep for such.
FORMATTED = "Bold, italic, red and H2O. Read more or go to the end.\rRight \uf0e0"


def numbering():
    """Numbers for the second group of runs, in PowerPoint 2000's settings."""
    none = struct.pack("<III", 0, 0, 0)
    numbers = struct.pack("<IHHHII", 3 << 24, 1, 2, 3, 0, 0)
    return atom(0x0FAC, none + numbers)


def list_slide():
    runs = [(5, characters(bold=True)), (1, characters()), (7, characters(italic=True)), (1, characters()),
            (3, characters(underline=True, color=own("dc2626"))), (6, characters()), (1, characters(position=-25)),
            (None, characters())]
    formatted = text(OTHER, FORMATTED, [(FORMATTED.index("Right"), 0, paragraph(line=-240, after=50)),
                                        (None, 0, paragraph(align=2))], runs,
                     extra=link(1, FORMATTED.index("Read"), FORMATTED.index(" or go"))
                     + link(2, FORMATTED.index("the end"), FORMATTED.index(".\r")))
    tags = box(0x1388, box(0x138A, string("___PPT9"), atom(0x138B, numbering())))
    return slide(4, 1, MAIN, 7, [
        shape(0x1002, 1, {0x301: 0x402}, (288, 173, 5184, 720), data=placeholder(13),
              content=atom(0x0F9E, struct.pack("<I", 0))),
        shape(0x1003, 1, {0x301: 0x403}, (288, 1008, 5184, 1900), data=placeholder(14, 1) + tags,
              content=atom(0x0F9E, struct.pack("<I", 1))),
        shape(0x1004, 202, NO_FRAME, (288, 3000, 5184, 800), content=formatted),
    ])


def list_texts():
    """The texts of the list slide, which stand with the list of slides."""
    first = len("Collect the rain\r")
    second = len("Clean the gutters\r")
    third = len("Twice a year\r")
    rest = len(LISTS) + 1 - first - second - third
    ruler = atom(0x0FA6, struct.pack("<Ihh", 1 << 3 | 1 << 8, 240, 0))
    return (text(TITLE, "Harvesting rainwater")
            + text(BODY, LISTS,
                   [(first, 0, paragraph()), (second, 1, paragraph()),
                    (third, 1, paragraph(char=ord("\u00fc"), font=WINGDINGS)), (rest, 0, paragraph())],
                   [(first + second + third, characters(size=24, group=0)), (rest, characters(size=24, group=1))],
                   extra=ruler))


def shapes_slide():
    line = {0x1C0: TEXT, 0x1CB: 19050, 0x1FF: 0x00080008}
    curve = points([(0, 0), (100, 0), (100, 100), (100, 160), (0, 160), (0, 100)])
    steps = struct.pack("<HHH", 5, 5, 2) + struct.pack("<5H", 0x4000, 2, 0x2001, 0x6001, 0x8000)
    sign = points([(50, 0), (100, 50), (50, 100), (0, 50)])
    turns = struct.pack("<HHH", 4, 4, 2) + struct.pack("<4H", 0x4000, 3, 0x6001, 0x8000)
    cells = []
    for row, names in enumerate((("Month", "Litres"), ("June", "420"), ("July", "515"))):
        for column, name in enumerate(names):
            fill = {0x181: FILL if row == 0 else 0x00F6F4F3, 0x1BF: FILLED, **line, 0x87: 1}
            color = own("ffffff") if row == 0 else scheme(1)
            cells.append(shape(0x1420 + row * 2 + column, 1, fill, child=(column * 1000, row * 300, 1000, 300),
                               content=text(OTHER, name, runs=[(None, characters(row == 0, size=14, color=color))]),
                               flags=0xA02))
    return slide(5, 6, MAIN, 7, [
        shape(0x1402, 1, {0x301: 0x402}, (288, 173, 5184, 720), data=placeholder(13), content=text(TITLE, "Shapes")),
        shape(0x1403, 2, {0x181: ACCENT, 0x1BF: FILLED, 0x147: 5400, 0x87: 1, **line}, (288, 1000, 1200, 500),
              content=text(OTHER, "To the start", [(None, 0, paragraph(align=1))]), data=click(action=3, jump=3)),
        # Half as light as its fill color would be.
        shape(0x1404, 3, {0x180: 7, 0x181: FILL, 0x183: 0x108002F0, 0x18B: 0, 0x1BF: FILLED, 0x1FF: UNLINED,
                          4: 30 << 16}, (1700, 1000, 900, 500)),
        shape(0x1405, 20, {**line, 0x1CE: 6, 0x1D1: 1}, (2800, 1000, 700, 500)),
        shape(0x1406, 0, {0x142: 100, 0x143: 160, 0x145: curve, 0x146: steps, 0x181: 0x004B8B3C, 0x1BF: FILLED},
              (3700, 1000, 500, 500)),
        shape(0x1407, 136, {0xC0: "Water".encode("utf-16le") + b"\0\0", 0xC3: 36 << 16, 0x181: 0x000000FF},
              (4400, 1000, 1000, 500)),
        group(0x1408, (288, 1800, 2400, 1080), (0, 0, 2000, 900), cells),
        shape(0x1409, 75, {0x4104: 1, 0x102: 16384, 0x1FF: UNLINED}, (3000, 1800, 900, 600), data=click(1)),
        shape(0x140A, 75, {0x4104: 2, 0x1FF: UNLINED}, (4100, 1800, 1300, 520)),
        shape(0x140B, 75, {0x4104: 9}, (4100, 2600, 100, 100)),
        shape(0x140C, 1, {0x180: 3, 0x4186: 1, 0x1BF: FILLED, **line}, (3000, 2700, 900, 600)),
        shape(0x140D, 96, {0x181: ACCENT, 0x1BF: FILLED, **line}, (288, 3100, 400, 400)),
        shape(0x140E, 135, {0x181: FILL, 0x1BF: FILLED, 0x1FF: UNLINED}, (800, 3100, 400, 400)),
        shape(0x140F, 193, {0x181: 0x004B8B3C, 0x1BF: FILLED, **line}, (1312, 3100, 400, 400), data=click(action=3, jump=1)),
        # Drawn by hand, but not of the kind for that, with a list of points
        # whose size leaves out its head.
        shape(0x1410, 100, {0x142: 100, 0x143: 100, 0x145: Headless(sign), 0x146: turns, 0x181: 0x000000FF,
                            0x1BF: FILLED, 0x1FF: UNLINED}, (1824, 3100, 400, 400)),
        # Hidden, which the second record of its settings does not repeat.
        shape(0x1411, 1, {0x181: FILL, 0x1BF: FILLED, 0x3BF: 0x00020002}, (2336, 3100, 400, 400),
              content=text(OTHER, "Hidden"), more={0x3BF: 0x04000400}),
    ], more=box(0x0FD9, atom(0x0FDA, struct.pack("<HH", 0, 0x08))))


def dark_slide():
    return slide(6, 1, MAIN, 1, [
        shape(0x1802, 1, {0x301: 0x402}, (288, 173, 5184, 720), data=placeholder(13), content=text(TITLE, "The end")),
        shape(0x1803, 1, {0x181: FILL, 0x1BF: FILLED, 0x1FF: UNLINED, 0x85: 2, 0x87: 1}, (1500, 1700, 2700, 800),
              content=text(OTHER, "Colors of its own", [(None, 0, paragraph(align=1))])),
    ], own_colors=DARK)


# The file -----------------------------------------------------------------

def pictures():
    """The Pictures stream and the store that names what is in it."""
    image = record(0, 0x6E0, 0xF01E, bytes(16) + b"\xff" + png(48, 32))
    wmf = metafile_blip("wmf", metafile_fixture.table_wmf(), 3000 * 635, 1200 * 635, (0, 0, 300, 120))
    # The first picture is not at the start: that place reads as none.
    lead = record(0, 0x6E0, 0xF01E, bytes(17))
    stream = lead + image + wmf
    return stream, [store_entry(image, 6, len(lead)), store_entry(wmf, 3, len(lead) + len(image))]


def persists(entries):
    data = b""
    for i, (number, master, texts) in enumerate(entries):
        data += atom(0x03F3, struct.pack("<IIiII", number, 4, 0, master, 0)) + texts
    return data


def hyperlink(number, target=None, place=None):
    parts = [atom(0x0FD3, struct.pack("<I", number)), string("Link")]
    if target:
        parts.append(string(target, 1))
    if place:
        parts.append(string(place, 3))
    return box(0x0FD7, *parts)


def document(entries):
    fonts = [atom(0x0FB7, name.encode("utf-16le").ljust(64, b"\0") + bytes(4), i) for i, name in enumerate(FONTS)]
    defaults = options({0x181: FILL, 0x1C0: TEXT, 0x1CB: 9525, 0x1FF: 0x00080008})
    shared = record(0xF, 0, 0xF000, record(0xF, len(entries), 0xF001, b"".join(entries)) + defaults)
    slides = [(3, 256, b""), (4, 257, list_texts()), (5, 258, b""), (6, 259, b"")]
    return box(0x03E8,
               atom(0x03E9, struct.pack("<6iIIHHBBBB", WIDTH, HEIGHT, HEIGHT, WIDTH, 5, 10, 0, 0, 1, 0, 0, 1, 0, 1),
                    version=1),
               box(0x0409, atom(0x040A, struct.pack("<I", 2)), hyperlink(1, "https://example.com/rain?a=1&b=2"),
                   hyperlink(2, place="259,4,The end")),
               box(0x03F2, box(0x07D5, *fonts), atom(0x0FA4, characters(font=ARIAL, size=18, color=scheme(1))),
                   atom(0x0FA5, paragraph(False, line=100))),
               box(0x040B, shared),
               box(0x0FF0, persists([(7, MAIN, b""), (2, TITLES, b"")]), instance=1),
               box(0x0FD9, atom(0x0FDA, struct.pack("<HH", 0, 0x2D)), string("24 December"),
                   string("Boffin Coders", 2), instance=3),
               box(0x0FF0, persists(slides)),
               atom(0x03EA))


def write():
    """The streams of the file, by name."""
    media, entries = pictures()
    stream = b""
    before = 0
    places = {}
    saves = [
        {1: document(entries), 2: title_master(), 3: title_slide("The first title"), 4: list_slide(),
         5: shapes_slide(), 6: dark_slide(), 7: main_master()},
        {3: title_slide("Rain & wind")},
    ]
    for save in saves:
        changed = {}
        for number, data in save.items():
            changed[number] = len(stream)
            stream += data
        directory = len(stream)
        first = min(changed)
        stream += atom(0x1772, struct.pack("<I", first | len(changed) << 20)
                       + b"".join(struct.pack("<I", changed[number]) for number in sorted(changed)))
        edit = len(stream)
        stream += atom(0x0FF5, struct.pack("<IIIIIIHH", 256, 0x03000000, before, directory, 1, 7, 1, 0))
        before = edit
        places.update(changed)
    name = b"Author"
    user = atom(0x0FF6, struct.pack("<IIIHHBBH", 0x14, 0xE391C05F, before, len(name), 0x03F4, 3, 0, 0) + name
                + struct.pack("<I", 8) + name.decode().encode("utf-16le"))
    return [("Current User", user), ("PowerPoint Document", stream), ("Pictures", media)]
