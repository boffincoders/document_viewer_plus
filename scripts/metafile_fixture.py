"""Writes WMF and EMF pictures, the drawings of Windows programs.

Layouts follow [MS-WMF] and [MS-EMF]. The WMF picture is a small table, as
spreadsheets leave in documents, and the EMF picture a bar chart.
"""

import struct


def rgb(red, green, blue):
    return red | green << 8 | blue << 16


BLACK = rgb(0, 0, 0)
WHITE = rgb(0xFF, 0xFF, 0xFF)
BLUE = rgb(0x1F, 0x54, 0x99)
GREEN = rgb(0x2E, 0x9E, 0x6B)
GOLD = rgb(0xE0, 0xA0, 0x20)
GRAY = rgb(0xC0, 0xC0, 0xC0)
PALE = rgb(0xE3, 0xEC, 0xF7)


def dib(width, height, pixel):
    """A bitmap without a file header; pixel gives (blue, green, red)."""
    rows = b"".join(
        b"".join(bytes(pixel(x, y)) for x in range(width)).ljust((width * 3 + 3) // 4 * 4, b"\0")
        for y in reversed(range(height))
    )
    return struct.pack("<IiiHHIIiiII", 40, width, height, 1, 24, 0, len(rows), 0, 0, 0, 0) + rows


# WMF ------------------------------------------------------------------------


def wmf_record(function, params=b""):
    params += b"\0" * (len(params) % 2)
    return struct.pack("<IH", 3 + len(params) // 2, function) + params


def shorts(*values):
    return struct.pack("<%dh" % len(values), *values)


def wmf_font(height, name, weight=400, italic=0):
    return wmf_record(0x02FB, shorts(height, 0, 0, 0, weight) + bytes([italic, 0, 0, 0, 0, 0, 0, 0])
                      + name.encode("cp1252") + b"\0")


def wmf_text(x, y, text, advance=0, options=0, box=None):
    raw = text.encode("cp1252")
    params = shorts(y, x, len(raw), options)
    if box:
        params += shorts(*box)
    params += raw + b"\0" * (len(raw) % 2)
    if advance:
        params += shorts(*[advance] * len(raw))
    return wmf_record(0x0A32, params)


def wmf(records, bounds=None):
    body = b"".join(records) + wmf_record(0)
    largest = max(struct.unpack_from("<I", record)[0] for record in records)
    head = struct.pack("<HHHIHIH", 1, 9, 0x0300, 9 + len(body) // 2, 16, largest, 0)
    placeable = b""
    if bounds:
        placeable = struct.pack("<IH4hHI", 0x9AC6CDD7, 0, *bounds, 96, 0)
        total = 0
        for word in struct.unpack("<10H", placeable):
            total ^= word
        placeable += struct.pack("<H", total)
    return placeable + head + body


def table_wmf():
    """Three rows of two columns: a filled head, lines and aligned text."""
    records = [
        wmf_record(0x020B, shorts(0, 0)),  # window origin
        wmf_record(0x020C, shorts(120, 300)),  # window extent: height, width
        wmf_record(0x0102, shorts(1)),  # transparent background
        wmf_record(0x02FC, shorts(0) + struct.pack("<I", PALE) + shorts(0)),  # 0: brush
        wmf_record(0x02FA, shorts(0, 1, 0) + struct.pack("<I", BLUE)),  # 1: pen
        wmf_font(-22, "Arial", weight=700),  # 2
        wmf_font(-22, "Arial"),  # 3
        wmf_record(0x012D, shorts(0)),
        wmf_record(0x012D, shorts(1)),
        # The head is filled with the brush.
        wmf_record(0x061D, struct.pack("<I", 0x00F00021) + shorts(40, 300, 0, 0)),
    ]
    for y in (0, 40, 80, 119):
        records += [wmf_record(0x0214, shorts(y, 0)), wmf_record(0x0213, shorts(y, 299))]
    for x in (0, 160, 299):
        records += [wmf_record(0x0214, shorts(0, x)), wmf_record(0x0213, shorts(119, x))]
    records += [wmf_record(0x012D, shorts(2)), wmf_text(10, 8, "Tank"), wmf_text(170, 8, "Liters")]
    records += [wmf_record(0x012D, shorts(3)), wmf_text(10, 48, "North"), wmf_text(10, 88, "South")]
    # Numbers end at the right, with stated widths.
    records += [wmf_record(0x012E, shorts(2)), wmf_text(290, 48, "2400", 12), wmf_text(290, 88, "1800", 12)]
    return wmf(records)


# EMF ------------------------------------------------------------------------


def emf_record(kind, params=b""):
    params += b"\0" * (-len(params) % 4)
    return struct.pack("<II", kind, 8 + len(params)) + params


def ints(*values):
    return b"".join(struct.pack("<i", value) if value < 0 else struct.pack("<I", value) for value in values)


def emf_font(handle, height, name, weight=400, italic=0, escapement=0):
    return emf_record(82, ints(handle, height, 0, escapement, 0, weight) + bytes([italic, 0, 0, 0, 0, 0, 0, 0])
                      + name.encode("utf-16le").ljust(64, b"\0"))


def emf_text(x, y, text, advance=0, options=0, box=(0, 0, 0, 0)):
    raw = text.encode("utf-16le")
    padded = raw + b"\0" * (-len(raw) % 4)
    start = 76
    widths = ints(*[advance] * len(text)) if advance else b""
    return emf_record(84, ints(0, 0, 0, 0, 1) + struct.pack("<ff", 1, 1)
                      + ints(x, y, len(text), start, options, *box, start + len(padded) if advance else 0)
                      + padded + widths)


def emf_points(kind, points):
    """A record of points as short numbers."""
    return emf_record(kind, ints(0, 0, 0, 0, len(points)) + b"".join(shorts(x, y) for x, y in points))


def emf(records, width, height):
    """A picture of width by height pixels of a device with four in a
    millimeter."""
    body = b"".join(records) + emf_record(14, ints(0, 16, 20))
    frame = (0, 0, width * 25, height * 25)
    size = 88 + len(body)
    head = ints(1, 88, 0, 0, width - 1, height - 1, *frame, 0x464D4520, 0x10000, size, len(records) + 2)
    head += struct.pack("<HH", 8, 0) + ints(0, 0, 0, 1280, 1024, 320, 256)
    return head + body


def chart_emf():
    """Bars over grid lines, a curve, labels, a turned title and a picture."""
    records = [
        emf_record(17, ints(8)),  # own scale
        emf_record(9, ints(4000, 2400)),
        emf_record(11, ints(400, 240)),
        emf_record(18, ints(1)),
        emf_record(38, ints(1, 0, 10, 0, GRAY)),
        emf_record(37, ints(1)),
    ]
    for y in (400, 900, 1400, 1900):
        records.append(emf_points(87, [(600, y), (3800, y)]))
    records.append(emf_record(37, ints(0x80000008)))  # no pen
    for handle, (color, x, top) in enumerate(((BLUE, 800, 700), (GREEN, 1800, 1100), (GOLD, 2800, 500)), 2):
        records += [
            emf_record(39, ints(handle, 0, color, 0)),
            emf_record(37, ints(handle)),
            emf_points(86, [(x, top), (x + 600, top), (x + 600, 1900), (x, 1900)]),
        ]
    records += [
        emf_record(38, ints(5, 1, 30, 0, BLACK)),  # dashed
        emf_record(37, ints(5)),
        emf_points(85, [(700, 1500), (1500, 300), (2500, 1700), (3700, 450)]),
        emf_font(6, -200, "Arial"),
        emf_record(37, ints(6)),
        emf_record(22, ints(6)),  # centered
        emf_text(1100, 2000, "North", 110),
        emf_text(2100, 2000, "South"),
        emf_text(3100, 2000, "East"),
        emf_font(7, -200, "Arial", weight=700, escapement=900),
        emf_record(37, ints(7)),
        emf_text(150, 1150, "Liters"),
    ]
    picture = dib(2, 2, lambda x, y: (0x20, 0x20, 0xD0) if (x + y) % 2 else (0xFF, 0xFF, 0xFF))
    records.append(emf_record(81, ints(0, 0, 0, 0, 3500, 100, 0, 0, 2, 2, 80, 40, 120, len(picture) - 40,
                                       0, 0x00CC0020, 300, 200) + picture))
    return emf(records, 400, 240)
