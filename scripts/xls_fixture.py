"""Writes the records of sample.xls, an Excel 97-2003 workbook.

The sheets hold one of everything the reader supports, and a chart, which it
leaves out.
"""

import struct

BOF, EOF, CONTINUE = 0x809, 0x0A, 0x3C
WORKBOOK, WORKSHEET, CHART = 0x05, 0x10, 0x20

# The formats of named styles come first, then those of cells, in this order.
NAMED = 15
PLAIN, HEADING, MONEY, DATE, SHARE, FILLED, WRAPPED = range(NAMED, NAMED + 7)

# 45,000 days after the last day of 1899 is 15 March 2023.
DAY = 45000


def record(kind, data=b""):
    return struct.pack("<HH", kind, len(data)) + data


def text(value, short=False):
    wide = any(ord(char) > 0xFF for char in value)
    encoded = value.encode("utf-16le" if wide else "latin-1")
    length = len(value.encode("utf-16le")) // 2
    return struct.pack("<BB" if short else "<HB", length, wide) + encoded


def begin(kind):
    return record(BOF, struct.pack("<HHHHII", 0x0600, kind, 0x0DBB, 1996, 0, 6))


def font(size, color=0x7FFF, weight=400, flags=0, underline=0):
    return record(0x31, struct.pack(
        "<HHHHHBBBB", size * 20, flags, color, weight, 0, underline, 0, 0, 0)
        + text("Arial", short=True))


def cell_format(font_index=0, number=0, align=0x20, fill=None, line=0, named=False):
    sides = line | line << 4 | line << 8 | line << 12
    colors = 8 | 8 << 7  # The color of the left and right lines.
    more = 8 | 8 << 7 | (1 << 26 if fill is not None else 0)
    area = (fill if fill is not None else 64) | 65 << 7
    return record(0xE0, struct.pack(
        "<HHHBBBBIIH", font_index, number, 0xFFF5 if named else 1, align, 0, 0,
        0 if named else 0xFC,  # Every setting of a cell's format counts.
        sides | colors << 16, more, area))


def cell(kind, row, column, style, data=b""):
    return record(kind, struct.pack("<HHH", row, column, style) + data)


def number(row, column, style, value):
    return cell(0x203, row, column, style, struct.pack("<d", value))


def formula(row, column, style, result):
    tokens = b"\x1e\x01\x00"  # The number 1; readers show the saved result.
    return cell(0x06, row, column, style,
                result + struct.pack("<HIH", 0, 0, len(tokens)) + tokens)


def special(kind, value=0):
    return bytes([kind, 0, value, 0, 0, 0, 0xFF, 0xFF])


def shared_strings(values, long_text):
    """The shared texts; `long_text` goes on in a second record, where its
    characters change from one byte to two."""
    head = struct.pack("<II", len(values) + 1, len(values) + 1)
    first = head + b"".join(text(value) for value in values)
    narrow, wide = long_text
    first += struct.pack("<HB", len(narrow) + len(wide), 0) + narrow.encode("latin-1")
    return record(0xFC, first) + record(
        CONTINUE, b"\x01" + wide.encode("utf-16le"))


def web_link(row, column, address):
    address = (address + "\0").encode("utf-16le")
    moniker = bytes.fromhex("e0c9ea79f9bace118c8200aa004ba90b")
    return _link(row, column, 0x03,
                 moniker + struct.pack("<I", len(address)) + address)


def sheet_link(row, column, place):
    place += "\0"
    return _link(row, column, 0x08,
                 struct.pack("<I", len(place)) + place.encode("utf-16le"))


def _link(row, column, flags, data):
    kind = bytes.fromhex("d0c9ea79f9bace118c8200aa004ba90b")
    return record(0x1B8, struct.pack("<HHHH", row, row, column, column) + kind
                  + struct.pack("<II", 2, flags) + data)


def item(kind, data, instance=0, version=0):
    return struct.pack("<HHI", instance << 4 | version, kind, len(data)) + data


def holder(kind, *items):
    return item(kind, b"".join(items), version=0x0F)


def picture_store(png):
    blip = item(0xF01E, bytes(16) + b"\xff" + png, instance=0x6E0)
    entry = item(0xF007, bytes([6, 6]) + bytes(16) + struct.pack(
        "<HIII", 0xFF, len(blip), 1, 0) + bytes(4) + blip, instance=6, version=2)
    return record(0xEB, holder(0xF000, item(
        0xF001, entry, instance=1, version=0x0F)))


def shape(number, kind, anchor, properties=b""):
    count = len(properties) // 6
    return holder(
        0xF004,
        item(0xF00A, struct.pack("<II", number, 0xA00), instance=kind, version=2),
        item(0xF00B, properties, instance=count, version=3),
        item(0xF010, struct.pack("<9H", 0, *anchor)),
        item(0xF011, b""))


def drawing_object(kind, number):
    return record(0x5D, struct.pack("<HHHHH", 0x15, 0x12, kind, number, 0x6011)
                  + bytes(12) + bytes(4))


def workbook_stream(png):
    budget_texts = ["Rainwater", "Cost", "Date", "Tank"]
    long_text = ("Tanks are cleaned each year. ", "雨水は毎年です。")

    # Colors 8, 9 and 13 are used: the heading, its text and the filled row.
    palette = [(31, 84, 153), (255, 255, 255)] + [(255, 230, 153)] * 54
    head = b"".join([
        begin(WORKBOOK),
        record(0x42, struct.pack("<H", 1200)),
        record(0x22, struct.pack("<H", 0)),
        font(10), font(10), font(10), font(10),
        # The next font is number 5: there is no font 4.
        font(12, color=9, weight=700),
        record(0x41E, struct.pack("<H", 164) + text('"$"#,##0.00')),
        *[cell_format(named=True)] * NAMED,
        cell_format(),
        cell_format(font_index=5, align=0x12, fill=8, line=1),
        cell_format(number=164),
        cell_format(number=14),
        cell_format(number=10),
        cell_format(fill=13),
        cell_format(align=0x28),
        record(0x92, struct.pack("<H", len(palette)) + b"".join(
            bytes([*color, 0]) for color in palette)),
    ])
    tail = (picture_store(png) + shared_strings(budget_texts, long_text)
            + record(EOF))

    names = [("Budget", 0, 0), ("Secret", 1, 0), ("Chart", 0, 2), ("Notes", 0, 0)]
    sheets = [budget_sheet(), secret_sheet(), begin(CHART) + record(EOF),
              notes_sheet()]
    size = sum(len(record(0x85, bytes(6) + text(name, short=True)))
               for name, _, _ in names)
    offset = len(head) + size + len(tail)
    listing = b""
    for (name, hidden, kind), sheet in zip(names, sheets):
        listing += record(0x85, struct.pack("<IBB", offset, hidden, kind)
                          + text(name, short=True))
        offset += len(sheet)
    return head + listing + tail + b"".join(sheets)


def row(index):
    height, flags = {0: (480, 0x140), 7: (300, 0x120)}.get(index, (0x8000 | 300, 0x100))
    return record(0x208, struct.pack("<HHHHHHI", index, 0, 3, height, 0, 0, flags))


def budget_sheet():
    note = "Price from the 2023 offer."
    # The shapes belong to one drawing, cut where their objects stand.
    picture = shape(1025, 75, (0, 0, 9, 0, 1, 512, 13, 128),
                    struct.pack("<HI", 0x4104, 1))
    chart = shape(1026, 201, (2, 0, 9, 0, 3, 0, 13, 0))
    comment = shape(1027, 202, (2, 0, 1, 0, 3, 0, 4, 0))
    group = holder(0xF004, item(0xF009, bytes(16), version=1),
                   item(0xF00A, struct.pack("<II", 1024, 5), version=2))
    shapes = holder(0xF003, group, picture, chart, comment)
    drawing = holder(0xF002, item(0xF008, struct.pack("<II", 4, 1027), instance=1),
                     shapes)
    second = len(drawing) - len(comment)
    first = second - len(chart)
    return b"".join([
        begin(WORKSHEET),
        record(0x225, struct.pack("<HH", 0, 300)),
        record(0x55, struct.pack("<H", 10)),
        record(0x7D, struct.pack("<HHHHHH", 0, 0, 20 * 256, 0, 0, 0)),
        record(0x7D, struct.pack("<HHHHHH", 3, 3, 10 * 256, 0, 1, 0)),
        record(0x200, struct.pack("<IIHHH", 0, 14, 0, 4, 0)),
        *[row(index) for index in range(14)],
        cell(0xFD, 0, 0, HEADING, struct.pack("<I", 0)),
        cell(0xFD, 0, 1, HEADING, struct.pack("<I", 1)),
        cell(0xFD, 0, 2, HEADING, struct.pack("<I", 2)),
        cell(0xFD, 1, 0, PLAIN, struct.pack("<I", 3)),
        number(1, 1, MONEY, 120),
        number(1, 2, DATE, DAY),
        cell(0x204, 2, 0, PLAIN, text("Pump")),
        formula(2, 1, MONEY, struct.pack("<d", 240)),
        # 12.5 as a fraction cut to its first 30 bits.
        cell(0x27E, 2, 2, PLAIN, struct.pack("<d", 12.5)[4:]),
        cell(0xD6, 3, 0, PLAIN, text("Share") + struct.pack("<H", 0)),
        number(3, 1, SHARE, 0.256),
        formula(3, 2, PLAIN, special(0)),
        record(0x207, text("On time")),
        # -3, then 7.25 as hundredths.
        record(0xBD, struct.pack("<HHHiHiH", 4, 0, PLAIN, -3 * 4 | 2, PLAIN,
                                 725 * 4 | 3, 1)),
        cell(0x205, 5, 0, PLAIN, b"\x01\x00"),
        cell(0x205, 5, 1, PLAIN, b"\x07\x01"),
        formula(5, 2, PLAIN, special(1, 0)),
        formula(6, 2, PLAIN, special(2, 0x2A)),
        cell(0x204, 6, 0, WRAPPED, text("Read the notes")),
        cell(0x201, 6, 1, WRAPPED),
        cell(0x204, 7, 0, PLAIN, text("Hidden row")),
        record(0xBE, struct.pack("<HHHHHH", 8, 0, FILLED, FILLED, FILLED, 2)),
        cell(0xFD, 13, 0, PLAIN, struct.pack("<I", 4)),
        record(0xEC, drawing[:first]),
        drawing_object(8, 1),
        # A chart in the sheet, whose cells are not the sheet's.
        record(0xEC, drawing[first:second]),
        drawing_object(5, 3),
        begin(CHART), number(0, 0, PLAIN, 999), record(EOF),
        record(0xEC, drawing[second:]),
        drawing_object(25, 2),
        record(0x1B6, struct.pack("<HHHHHHI", 0x212, 0, 0, 0, 0, len(note), 0)),
        record(CONTINUE, b"\x00" + note.encode("latin-1")),
        record(CONTINUE, bytes(16)),
        record(0x1C, struct.pack("<HHHH", 1, 1, 0, 2) + text("Author") + b"\x00"),
        record(0x23E, struct.pack("<HHHIHHI", 0x06BE, 0, 0, 64, 0, 0, 0)),
        record(0x41, struct.pack("<HHHHH", 0, 1, 1, 0, 2)),
        record(0xE5, struct.pack("<HHHHH", 1, 6, 6, 0, 1)),
        web_link(0, 0, "https://example.com/water"),
        web_link(0, 1, "javascript:alert(1)"),
        sheet_link(6, 0, "Notes!A1"),
        record(EOF),
    ])


def secret_sheet():
    return (begin(WORKSHEET) + cell(0x204, 0, 0, PLAIN, text("Hidden sheet"))
            + record(EOF))


def notes_sheet():
    return (begin(WORKSHEET)
            + cell(0x204, 0, 0, PLAIN, text("Drinking water needs filtration."))
            + record(0x23E, struct.pack("<HHHIHHI", 0x06B4, 0, 0, 64, 0, 0, 0))
            + record(EOF))
