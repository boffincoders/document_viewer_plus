#!/usr/bin/env python3
"""Generates the small PDF fixtures used by tests and the example app.

Writes to test/fixtures/ and example/assets/documents/:
  sample.pdf     three pages of different sizes with large page labels
  rotated.pdf    one page with /Rotate 90
  corrupt.pdf    a PDF header followed by garbage
  article.pdf    three pages of wrapped prose, for text search and summaries
  sample.docx    two DOCX pages with styled text, a table, an image, an
                 external link and a javascript: link (must be neutralised)
  sample.pptx    two slides: title, grouped text, a picture, an external
                 link, a javascript: link and a link to the other slide
  sample.xlsx    two sheets: cached formula, shared strings, an inline
                 string, an external link and a javascript: link
  sample.doc     Word 97-2003 text with a page break (reading pages)
  formats.xlsx   (not in the example gallery) a sheet of numbers with custom
                 and built-in number formats (date, currency, time, percent,
                 decimals, thousands, negatives in parentheses) and a
                 "Layout" sheet: column widths, a hidden column and row, a
                 tall row, text running into empty cells, wrapped text, a
                 number too wide for its column, top alignment
  encrypted.xlsx an OLE package with EncryptedPackage, named like a workbook
  outline.pdf    three pages and a two-level outline, plus one entry with
                 no destination (not shown in the example gallery)
  encrypted.pdf  sample.pdf encrypted with the user password "secret"
                 (needs qpdf; kept when it exists, since qpdf output varies;
                 delete it to regenerate)
  colorful.pdf   two poster pages of flat color with bookmarks, for the
                 example gallery
  colorful.docx  a shaded heading, a striped picture and a colored table
  colorful.pptx  two slides of filled shapes
  colorful.xlsx  a sheet of filled cells (the gallery thumbnail) and a
                 second sheet of season colors

Usage: python3 scripts/generate_fixtures.py
"""

import io
import pathlib
import struct
import zipfile
import zlib
import shutil
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUTPUTS = [ROOT / "test" / "fixtures", ROOT / "example" / "assets" / "documents"]

LETTER = (612, 792)
A5 = (420, 595)
LANDSCAPE = (792, 612)

# Header band colors (RGB 0..1) per page.
COLORS = [(0.12, 0.33, 0.62), (0.80, 0.45, 0.10), (0.20, 0.55, 0.30)]


def page_stream(label, size, color):
    width, height = size
    band = 90
    r, g, b = color
    return (
        f"{r} {g} {b} rg 0 {height - band} {width} {band} re f\n"
        f"0.92 0.92 0.92 rg 40 60 {width - 80} {height - band - 120} re f\n"
        f"BT /F1 48 Tf 1 1 1 rg 40 {height - 65} Td ({label}) Tj ET\n"
        f"BT /F1 14 Tf 0.2 0.2 0.2 rg 40 30 Td "
        f"(document_viewer_plus test fixture) Tj ET\n"
    ).encode("latin-1")


ARTICLE = [
    "Rainwater Harvesting in Small Towns",
    "Rainwater harvesting collects the water that falls on roofs and stores it "
    "for later use. Small towns adopt it because it lowers demand on the public "
    "supply during dry months. A typical household system has gutters, a first "
    "flush filter, a storage tank and a simple pump.",
    "The size of the storage tank decides how useful a system is. A tank that is "
    "too small overflows after the first heavy storm, while a tank that is too "
    "large is expensive and rarely fills. Most towns size the tank from roof "
    "area and the average monthly rainfall.",
    "Water quality is the main concern for residents. Roof water is safe for "
    "gardens, toilets and washing machines without treatment. Drinking water "
    "needs filtration and disinfection, and the tank must be cleaned every year.",
    "Costs and Savings",
    "A household system costs about the same as a new washing machine. The "
    "savings depend on rainfall, tank size and local water prices. In the pilot "
    "town, families with a storage tank used thirty percent less water from the "
    "public supply.",
    "Town councils can encourage rainwater harvesting with small grants. The "
    "pilot town paid half the cost of each storage tank and offered free "
    "installation advice. Within two years, one in five homes had a system.",
    "Maintenance and Long Term Results",
    "Maintenance is simple but easy to forget. Gutters must be cleared of leaves, "
    "the first flush filter must be emptied after storms, and the pump needs a "
    "check before summer. Councils that send seasonal reminders see fewer "
    "failed systems.",
    "After five years, the pilot town reported lower peak demand, fewer water "
    "restrictions and strong support from residents. Rainwater harvesting did "
    "not replace the public supply, but it made the town more resilient during "
    "droughts.",
]


def wrap(text, width):
    words, lines, line = text.split(), [], ""
    for word in words:
        candidate = f"{line} {word}".strip()
        if len(candidate) > width and line:
            lines.append(line)
            line = word
        else:
            line = candidate
    if line:
        lines.append(line)
    return lines


def article_pages():
    """Splits ARTICLE into pages of wrapped lines: list of (lines, heading_flags)."""
    pages, current = [], []
    per_page = 15
    for index, block in enumerate(ARTICLE):
        heading = index == 0 or len(block.split()) <= 6
        block_lines = [(block, True)] if heading else [(l, False) for l in wrap(block, 80)]
        if len(current) + len(block_lines) + 1 > per_page:
            pages.append(current)
            current = []
        current.extend(block_lines)
        current.append(("", False))
    if current:
        pages.append(current)
    return pages


def text_stream(lines, size):
    width, height = size
    out = [f"BT 72 {height - 72} Td 16 TL"]
    for text, heading in lines:
        escaped = text.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")
        font = "/F1 15 Tf" if heading else "/F1 11 Tf"
        out.append(f"{font} ({escaped}) Tj T*")
    out.append("ET")
    return ("\n".join(out) + "\n").encode("latin-1")


def build_text_pdf(pages, size=LETTER):
    pdf_pages = [(None, size, None, 0, text_stream(lines, size)) for lines in pages]
    return build_pdf(pdf_pages)


def _pdf_literal(text):
    escaped = text.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")
    return f"({escaped})"


def _visible_outline(nodes):
    total = 0
    for _, _, children in nodes:
        total += 1 + (_visible_outline(children) if children else 0)
    return total


def _write_outline(add, set_body, outline, page_ids):
    """outline: list of (title, page index or None, children)."""
    outlines_id = add(b"<< /Type /Outlines >>")

    def write_level(nodes, parent_id):
        item_ids = [add(b"<< >>") for _ in nodes]
        for index, (title, page_index, children) in enumerate(nodes):
            child_ids = write_level(children, item_ids[index]) if children else []
            parts = [f"/Title {_pdf_literal(title)}", f"/Parent {parent_id} 0 R"]
            if page_index is not None:
                parts.append(f"/Dest [{page_ids[page_index]} 0 R /Fit]")
            if child_ids:
                parts.append(f"/First {child_ids[0]} 0 R")
                parts.append(f"/Last {child_ids[-1]} 0 R")
                parts.append(f"/Count {_visible_outline(children)}")
            if index > 0:
                parts.append(f"/Prev {item_ids[index - 1]} 0 R")
            if index + 1 < len(item_ids):
                parts.append(f"/Next {item_ids[index + 1]} 0 R")
            set_body(item_ids[index], ("<< " + " ".join(parts) + " >>").encode("latin-1"))
        return item_ids

    top = write_level(outline, outlines_id)
    set_body(
        outlines_id,
        (
            f"<< /Type /Outlines /First {top[0]} 0 R /Last {top[-1]} 0 R "
            f"/Count {_visible_outline(outline)} >>"
        ).encode("latin-1"),
    )
    return outlines_id


def build_pdf(pages, outline=None):
    """pages: list of (label, (w, h), color, rotate).

    outline, when set, is a list of (title, zero-based page or None, children)
    written after the page tree and linked from the catalog.
    """
    objects = []

    def add(body):
        objects.append(body)
        return len(objects)

    def set_body(number, body):
        objects[number - 1] = body

    font = add(b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
    pages_id = len(objects) + 2 * len(pages) + 1  # written after the pages
    kids = []
    for entry in pages:
        label, size, color, rotate = entry[:4]
        stream = entry[4] if len(entry) > 4 else page_stream(label, size, color)
        content = add(
            b"<< /Length %d >>\nstream\n" % len(stream) + stream + b"endstream"
        )
        rotate_entry = f" /Rotate {rotate}" if rotate else ""
        page = add(
            (
                f"<< /Type /Page /Parent {pages_id} 0 R "
                f"/MediaBox [0 0 {size[0]} {size[1]}]{rotate_entry} "
                f"/Resources << /Font << /F1 {font} 0 R >> >> "
                f"/Contents {content} 0 R >>"
            ).encode("latin-1")
        )
        kids.append(page)
    kid_refs = " ".join(f"{k} 0 R" for k in kids)
    actual_pages = add(
        f"<< /Type /Pages /Kids [{kid_refs}] /Count {len(kids)} >>".encode("latin-1")
    )
    assert actual_pages == pages_id, (actual_pages, pages_id)
    outlines_id = (
        _write_outline(add, set_body, outline, kids) if outline else None
    )
    outlines_entry = f" /Outlines {outlines_id} 0 R" if outlines_id else ""
    catalog = add(
        f"<< /Type /Catalog /Pages {pages_id} 0 R{outlines_entry} >>".encode("latin-1")
    )

    out = bytearray(b"%PDF-1.4\n%\xe2\xe3\xcf\xd3\n")
    offsets = []
    for number, body in enumerate(objects, start=1):
        offsets.append(len(out))
        out += f"{number} 0 obj\n".encode() + body + b"\nendobj\n"
    xref = len(out)
    out += f"xref\n0 {len(objects) + 1}\n0000000000 65535 f \n".encode()
    for offset in offsets:
        out += f"{offset:010d} 00000 n \n".encode()
    out += (
        f"trailer\n<< /Size {len(objects) + 1} /Root {catalog} 0 R >>\n"
        f"startxref\n{xref}\n%%EOF\n"
    ).encode()
    return bytes(out)


# --- DOCX ---------------------------------------------------------------

W = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
R = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"


def docx_png(width, height, rgb):
    raw = b"".join(b"\x00" + bytes(rgb) * width for _ in range(height))

    def chunk(kind, data):
        body = kind + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body))

    return (b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw))
            + chunk(b"IEND", b""))


def docx_run(text, bold=False, italic=False, color=None, size=None):
    props = ""
    if bold:
        props += "<w:b/>"
    if italic:
        props += "<w:i/>"
    if color:
        props += f'<w:color w:val="{color}"/>'
    if size:
        props += f'<w:sz w:val="{size}"/>'
    rpr = f"<w:rPr>{props}</w:rPr>" if props else ""
    return f'<w:r>{rpr}<w:t xml:space="preserve">{text}</w:t></w:r>'


def para(*runs, style=None):
    ppr = f'<w:pPr><w:pStyle w:val="{style}"/></w:pPr>' if style else ""
    return f"<w:p>{ppr}{''.join(runs)}</w:p>"


def link(rid, text):
    return (f'<w:hyperlink r:id="{rid}"><w:r><w:rPr><w:color w:val="0563C1"/>'
            f'<w:u w:val="single"/></w:rPr><w:t>{text}</w:t></w:r></w:hyperlink>')


def table(rows):
    border = "".join(f'<w:{s} w:val="single" w:sz="4" w:color="888888"/>'
                     for s in ("top", "left", "bottom", "right", "insideH", "insideV"))
    body = "".join(
        "<w:tr>" + "".join(
            f'<w:tc><w:tcPr><w:tcW w:w="3000" w:type="dxa"/></w:tcPr>{para(docx_run(c, bold=i == 0))}</w:tc>'
            for c in row) + "</w:tr>"
        for i, row in enumerate(rows))
    return f'<w:tbl><w:tblPr><w:tblBorders>{border}</w:tblBorders></w:tblPr>{body}</w:tbl>'


def image(rid, cx, cy):
    return (
        '<w:p><w:r><w:drawing><wp:inline xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing">'
        f'<wp:extent cx="{cx}" cy="{cy}"/><wp:docPr id="1" name="Picture 1"/>'
        '<a:graphic xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">'
        '<a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">'
        '<pic:pic xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture">'
        '<pic:nvPicPr><pic:cNvPr id="1" name="square.png"/><pic:cNvPicPr/></pic:nvPicPr>'
        f'<pic:blipFill><a:blip r:embed="{rid}"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>'
        f'<pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="{cx}" cy="{cy}"/></a:xfrm>'
        '<a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic>'
        '</a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>')


def build_docx():
    page_break = '<w:p><w:r><w:br w:type="page"/></w:r></w:p>'
    body = "".join([
        para(docx_run("Quarterly Field Report", size=48), style="Heading1"),
        para(docx_run("This sample document checks "), docx_run("bold", bold=True), docx_run(", "),
             docx_run("italic", italic=True), docx_run(" and "), docx_run("coloured", color="C00000"),
             docx_run(" text, a table, an image and links.")),
        table([["Region", "Visits", "Notes"], ["North", "12", "Clear roads"],
               ["South", "9", "Heavy rain"]]),
        para(docx_run("An embedded image follows.")),
        image("rIdImg", 914400, 914400),
        para(docx_run("External link: "), link("rIdWeb", "example.com")),
        para(docx_run("Script link: "), link("rIdJs", "do not run")),
        page_break,
        para(docx_run("Second page", size=40), style="Heading1"),
        para(docx_run("The second page exists so page counts and page navigation can be tested.")),
        '<w:sectPr><w:pgSz w:w="12240" w:h="15840"/>'
        '<w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440"/></w:sectPr>',
    ])
    document = (f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
                f'<w:document xmlns:w="{W}" xmlns:r="{R}"><w:body>{body}</w:body></w:document>')
    styles = (f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:styles xmlns:w="{W}">'
              '<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/>'
              '<w:rPr><w:sz w:val="22"/></w:rPr></w:style>'
              '<w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/>'
              '<w:basedOn w:val="Normal"/><w:pPr><w:spacing w:after="200"/></w:pPr>'
              '<w:rPr><w:b/><w:color w:val="1F4E79"/></w:rPr></w:style></w:styles>')
    rels = (f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
            f'<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
            f'<Relationship Id="rIdStyles" Type="{R}/styles" Target="styles.xml"/>'
            f'<Relationship Id="rIdImg" Type="{R}/image" Target="media/square.png"/>'
            f'<Relationship Id="rIdWeb" Type="{R}/hyperlink" Target="https://example.com/" TargetMode="External"/>'
            f'<Relationship Id="rIdJs" Type="{R}/hyperlink" Target="javascript:alert(1)" TargetMode="External"/>'
            '</Relationships>')
    root_rels = ('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
                 '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
                 f'<Relationship Id="rId1" Type="{R}/officeDocument" Target="word/document.xml"/>'
                 '</Relationships>')
    types = ('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
             '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
             '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
             '<Default Extension="xml" ContentType="application/xml"/>'
             '<Default Extension="png" ContentType="image/png"/>'
             '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
             '<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>'
             '</Types>')
    fixed = (1980, 1, 1, 0, 0, 0)  # deterministic output
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w", zipfile.ZIP_DEFLATED) as z:
        for name, data in [("[Content_Types].xml", types), ("_rels/.rels", root_rels),
                           ("word/document.xml", document), ("word/styles.xml", styles),
                           ("word/_rels/document.xml.rels", rels),
                           ("word/media/square.png", docx_png(64, 64, (46, 125, 50)))]:
            info = zipfile.ZipInfo(name, fixed)
            info.compress_type = zipfile.ZIP_DEFLATED
            z.writestr(info, data if isinstance(data, bytes) else data.encode())
    return buffer.getvalue()


NS_REL = "http://schemas.openxmlformats.org/package/2006/relationships"
NS_OFFICE = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
CT = "http://schemas.openxmlformats.org/package/2006/content-types"


def _zip(parts):
    fixed = (1980, 1, 1, 0, 0, 0)
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w", zipfile.ZIP_DEFLATED) as archive:
        for name, data in parts:
            info = zipfile.ZipInfo(name, fixed)
            info.compress_type = zipfile.ZIP_DEFLATED
            archive.writestr(info, data if isinstance(data, bytes) else data.encode())
    return buffer.getvalue()


def _rels(pairs):
    body = "".join(
        f'<Relationship Id="{rid}" Type="{NS_OFFICE}/{kind}" Target="{target}"'
        + (' TargetMode="External"' if external else "")
        + "/>"
        for rid, kind, target, external in pairs
    )
    return (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<Relationships xmlns="{NS_REL}">{body}</Relationships>'
    )


def build_xlsx():
    shared = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" count="3" uniqueCount="3">'
        "<si><t>Rainwater</t></si><si><t>Cost</t></si><si><t>Tank</t></si></sst>"
    )
    workbook = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
        f'xmlns:r="{NS_OFFICE}"><sheets>'
        '<sheet name="Budget" sheetId="1" r:id="rId1"/>'
        '<sheet name="Notes" sheetId="2" r:id="rId2"/>'
        "</sheets></workbook>"
    )
    budget = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
        f'xmlns:r="{NS_OFFICE}"><sheetData>'
        '<row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c></row>'
        '<row r="2"><c r="A2" t="s"><v>2</v></c><c r="B2"><v>120</v></c></row>'
        '<row r="3"><c r="A3" t="inlineStr"><is><t>Pump</t></is></c>'
        "<c r=\"B3\"><f>B2*2</f><v>240</v></c></row>"
        "</sheetData><hyperlinks>"
        '<hyperlink ref="A1" r:id="rIdLink"/>'
        '<hyperlink ref="B1" r:id="rIdJs"/>'
        "</hyperlinks></worksheet>"
    )
    notes = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
        '<sheetData><row r="1"><c r="A1" t="inlineStr"><is>'
        "<t>Drinking water needs filtration.</t></is></c></row></sheetData></worksheet>"
    )
    types = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<Types xmlns="{CT}">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
        "</Types>"
    )
    return _zip([
        ("[Content_Types].xml", types),
        ("_rels/.rels", _rels([("rId1", "officeDocument", "xl/workbook.xml", False)])),
        ("xl/workbook.xml", workbook),
        ("xl/sharedStrings.xml", shared),
        ("xl/_rels/workbook.xml.rels", _rels([
            ("rId1", "worksheet", "worksheets/sheet1.xml", False),
            ("rId2", "worksheet", "worksheets/sheet2.xml", False),
        ])),
        ("xl/worksheets/sheet1.xml", budget),
        ("xl/worksheets/sheet2.xml", notes),
        ("xl/worksheets/_rels/sheet1.xml.rels", _rels([
            ("rIdLink", "hyperlink", "https://example.com/water", True),
            ("rIdJs", "hyperlink", "javascript:alert(1)", True),
        ])),
    ])


def build_formats_xlsx():
    main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
    # Style index -> numFmtId. 164-166 are custom formats below; the rest
    # are Excel built-ins.
    format_ids = [0, 164, 2, 165, 166, 10, 3, 39, 15, 0]
    xfs = "".join(
        f'<xf numFmtId="{fid}" fontId="0" fillId="0" borderId="0" xfId="0"'
        + (' applyNumberFormat="1"' if fid else "")
        + "/>"
        for fid in format_ids
    )
    # 10: wrap text, 11: right aligned, 12: top aligned.
    alignments = ['wrapText="1"', 'horizontal="right"', 'vertical="top"']
    xfs += "".join(
        '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0" '
        f'applyAlignment="1"><alignment {a}/></xf>'
        for a in alignments
    )
    format_ids += [0] * len(alignments)
    styles = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<styleSheet xmlns="{main}">'
        '<numFmts count="3">'
        '<numFmt numFmtId="164" formatCode="mm/dd/yy;@"/>'
        '<numFmt numFmtId="165" formatCode="&quot;€&quot;#,##0.00"/>'
        '<numFmt numFmtId="166" formatCode="h:mm;@"/>'
        "</numFmts>"
        '<fonts count="1"><font><sz val="11"/></font></fonts>'
        '<fills count="1"><fill><patternFill patternType="none"/></fill></fills>'
        f'<cellXfs count="{len(format_ids)}">{xfs}</cellXfs>'
        "</styleSheet>"
    )
    workbook = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<workbook xmlns="{main}" xmlns:r="{NS_OFFICE}"><sheets>'
        '<sheet name="Formats" sheetId="1" r:id="rId1"/>'
        '<sheet name="Layout" sheetId="2" r:id="rId3"/>'
        "</sheets></workbook>"
    )
    # (cell, style index, stored value)
    cells = [
        ("A1", 1, "42736"),  # 01/01/17
        ("B1", 2, "100"),  # 100.00
        ("C1", 3, "1234.5"),  # €1,234.50
        ("D1", 4, "0.45833333333333331"),  # 11:00
        ("E1", 5, "0.1"),  # 10.00%
        ("F1", 6, "1234567"),  # 1,234,567
        ("G1", 7, "-1234.5"),  # (1,234.50)
        ("H1", 8, "42737"),  # 2-Jan-17
        ("I1", 9, "0.30000000000000004"),  # General: 0.3
    ]
    row = "".join(f'<c r="{ref}" s="{style}"><v>{value}</v></c>' for ref, style, value in cells)
    sheet = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<worksheet xmlns="{main}"><sheetData>'
        f'<row r="1">{row}</row>'
        '<row r="2"><c r="A2" s="1" t="inlineStr"><is><t>Due</t></is></c></row>'
        "</sheetData></worksheet>"
    )
    def text(ref, value, style=0):
        return f'<c r="{ref}" s="{style}" t="inlineStr"><is><t>{value}</t></is></c>'

    # Column A is wide, B narrow, D hidden; row 2 is tall, row 3 hidden.
    layout = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<worksheet xmlns="{main}">'
        '<sheetFormatPr defaultRowHeight="15"/>'
        '<cols><col min="1" max="1" width="30.7109375" customWidth="1"/>'
        '<col min="2" max="2" width="5" customWidth="1"/>'
        '<col min="4" max="4" width="9" hidden="1"/></cols>'
        "<sheetData>"
        f'<row r="1">{text("A1", "Short")}<c r="B1"><v>123456789</v></c></row>'
        f'<row r="2" ht="40" customHeight="1">{text("A2", "Top", 12)}</row>'
        f'<row r="3" hidden="1">{text("A3", "Hidden row")}</row>'
        f'<row r="4">{text("B4", "This text runs across the empty cells")}'
        f'{text("F4", "Stop")}</row>'
        f'<row r="5">{text("C5", "Wrapped text that needs several lines", 10)}</row>'
        f'<row r="6">{text("C6", "Right aligned text runs left", 11)}</row>'
        "</sheetData></worksheet>"
    )
    types = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<Types xmlns="{CT}">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
        "</Types>"
    )
    return _zip([
        ("[Content_Types].xml", types),
        ("_rels/.rels", _rels([("rId1", "officeDocument", "xl/workbook.xml", False)])),
        ("xl/workbook.xml", workbook),
        ("xl/styles.xml", styles),
        ("xl/worksheets/sheet2.xml", layout),
        ("xl/_rels/workbook.xml.rels", _rels([
            ("rId1", "worksheet", "worksheets/sheet1.xml", False),
            ("rId2", "styles", "styles.xml", False),
            ("rId3", "worksheet", "worksheets/sheet2.xml", False),
        ])),
        ("xl/worksheets/sheet1.xml", sheet),
    ])


A = "http://schemas.openxmlformats.org/drawingml/2006/main"
P = "http://schemas.openxmlformats.org/presentationml/2006/main"


def _shape(text, x, y, cx, cy, extra="", link=None):
    click = f'<a:hlinkClick r:id="{link}"/>' if link else ""
    return (
        "<p:sp><p:spPr><a:xfrm>"
        f'<a:off x="{x}" y="{y}"/><a:ext cx="{cx}" cy="{cy}"/>'
        "</a:xfrm><a:solidFill><a:srgbClr val=\"1F4E79\"/></a:solidFill></p:spPr>"
        "<p:txBody><a:p><a:r>"
        f'<a:rPr sz="2400" b="1">{click}<a:solidFill><a:srgbClr val="FFFFFF"/></a:solidFill></a:rPr>'
        f"<a:t>{text}</a:t></a:r></a:p></p:txBody>{extra}</p:sp>"
    )


def build_pptx():
    slide_cx, slide_cy = 12192000, 6858000
    presentation = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<p:presentation xmlns:p="{P}" xmlns:r="{NS_OFFICE}" xmlns:a="{A}">'
        f'<p:sldSz cx="{slide_cx}" cy="{slide_cy}"/>'
        '<p:sldIdLst><p:sldId id="256" r:id="rId1"/><p:sldId id="257" r:id="rId2"/></p:sldIdLst>'
        "</p:presentation>"
    )
    picture = (
        "<p:pic><p:nvPicPr><p:cNvPr id=\"4\" name=\"dot\"/></p:nvPicPr>"
        '<p:blipFill><a:blip r:embed="rIdImg"/></p:blipFill><p:spPr><a:xfrm>'
        '<a:off x="1828800" y="3657600"/><a:ext cx="9525" cy="9525"/>'
        "</a:xfrm></p:spPr></p:pic>"
    )
    group = (
        "<p:grpSp><p:grpSpPr><a:xfrm>"
        '<a:off x="8000000" y="1905000"/><a:ext cx="4000000" cy="800000"/>'
        '<a:chOff x="0" y="0"/><a:chExt cx="4000000" cy="800000"/>'
        "</a:xfrm></p:grpSpPr>"
        + _shape("Grouped note", 0, 0, 3000000, 600000)
        + "</p:grpSp>"
    )
    slide1 = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<p:sld xmlns:p="{P}" xmlns:a="{A}" xmlns:r="{NS_OFFICE}"><p:cSld>'
        '<p:bg><p:bgPr><a:solidFill><a:srgbClr val="FFFFFF"/></a:solidFill></p:bgPr></p:bg>'
        "<p:spTree><p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/></p:nvGrpSpPr><p:grpSpPr/>"
        + _shape("Rainwater Harvesting", 457200, 365760, 9144000, 1200000)
        + _shape("Read more", 457200, 1800000, 3000000, 600000, link="rIdWeb")
        + _shape("Do not run", 457200, 2500000, 3000000, 600000, link="rIdJs")
        + group
        + picture
        + "</p:spTree></p:cSld></p:sld>"
    )
    slide2 = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<p:sld xmlns:p="{P}" xmlns:a="{A}" xmlns:r="{NS_OFFICE}"><p:cSld>'
        "<p:spTree><p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/></p:nvGrpSpPr><p:grpSpPr/>"
        + _shape("A storage tank holds the water.", 457200, 457200, 9144000, 1200000)
        + _shape("Back to start", 457200, 2000000, 3000000, 600000, link="rIdBack")
        + "</p:spTree></p:cSld></p:sld>"
    )
    types = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<Types xmlns="{CT}">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Default Extension="png" ContentType="image/png"/>'
        '<Override PartName="/ppt/presentation.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml"/>'
        "</Types>"
    )
    return _zip([
        ("[Content_Types].xml", types),
        ("_rels/.rels", _rels([("rId1", "officeDocument", "ppt/presentation.xml", False)])),
        ("ppt/presentation.xml", presentation),
        ("ppt/_rels/presentation.xml.rels", _rels([
            ("rId1", "slide", "slides/slide1.xml", False),
            ("rId2", "slide", "slides/slide2.xml", False),
        ])),
        ("ppt/slides/slide1.xml", slide1),
        ("ppt/slides/slide2.xml", slide2),
        ("ppt/slides/_rels/slide1.xml.rels", _rels([
            ("rIdWeb", "hyperlink", "https://example.com/water", True),
            ("rIdJs", "hyperlink", "javascript:alert(1)", True),
            ("rIdImg", "image", "../media/dot.png", False),
        ])),
        ("ppt/slides/_rels/slide2.xml.rels", _rels([
            ("rIdBack", "slide", "slide1.xml", False),
        ])),
        ("ppt/media/dot.png", docx_png(1, 1, (31, 78, 121))),
    ])


def _ole_entry(name, kind, start, size):
    data = bytearray(128)
    encoded = (name + "\0").encode("utf-16le")
    data[: len(encoded)] = encoded
    struct.pack_into("<H", data, 0x40, len(encoded))
    data[0x42] = kind
    for offset in (0x44, 0x48, 0x4C):
        struct.pack_into("<I", data, offset, 0xFFFFFFFF)
    struct.pack_into("<I", data, 0x74, start & 0xFFFFFFFF)
    struct.pack_into("<I", data, 0x78, size & 0xFFFFFFFF)
    return data


def compound_file(streams):
    """A CFB v3 file whose streams are each smaller than the mini cutoff."""
    mini = 64
    sector = 512
    end = 0xFFFFFFFE
    free = 0xFFFFFFFF
    mini_blob = bytearray()
    locations = []
    for name, payload in streams:
        if len(payload) >= 4096:
            raise ValueError(f"{name} must stay in the mini stream")
        if not payload:
            locations.append((name, end, 0))
            continue
        start = len(mini_blob) // mini
        pad = (mini - len(payload) % mini) % mini
        mini_blob.extend(payload)
        mini_blob.extend(bytes(pad))
        locations.append((name, start, len(payload)))
    logical = len(mini_blob)
    if logical % sector:
        mini_blob.extend(bytes(sector - logical % sector))
    data_sectors = len(mini_blob) // sector
    fat = [free] * (sector // 4)
    fat[0] = end
    fat[1] = end
    fat[2] = end
    for index in range(data_sectors):
        fat[3 + index] = end if index == data_sectors - 1 else 4 + index
    mini_fat = [free] * (sector // 4)
    for _name, start, size in locations:
        if size <= 0:
            continue
        count = (size + mini - 1) // mini
        for index in range(count - 1):
            mini_fat[start + index] = start + index + 1
        mini_fat[start + count - 1] = end
    directory = bytearray(sector)
    root_start = 3 if data_sectors else end
    entries = [_ole_entry("Root Entry", 5, root_start, logical)]
    entries.extend(_ole_entry(name, 2, start, size) for name, start, size in locations)
    for index, entry in enumerate(entries):
        directory[index * 128 : (index + 1) * 128] = entry
    header = bytearray(512)
    header[0:8] = bytes([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1])
    struct.pack_into("<H", header, 0x18, 0x003E)
    struct.pack_into("<H", header, 0x1A, 0x0003)
    struct.pack_into("<H", header, 0x1C, 0xFFFE)
    struct.pack_into("<H", header, 0x1E, 9)
    struct.pack_into("<H", header, 0x20, 6)
    struct.pack_into("<I", header, 0x2C, 1)
    struct.pack_into("<I", header, 0x30, 1)
    struct.pack_into("<I", header, 0x38, 4096)
    struct.pack_into("<I", header, 0x3C, 2)
    struct.pack_into("<I", header, 0x40, 1)
    struct.pack_into("<I", header, 0x44, end)
    struct.pack_into("<I", header, 0x4C, 0)
    for index in range(1, 109):
        struct.pack_into("<I", header, 0x4C + index * 4, free)

    def sector_bytes(values):
        return b"".join(struct.pack("<I", value) for value in values)

    return bytes(header) + sector_bytes(fat) + bytes(directory) + sector_bytes(mini_fat) + bytes(mini_blob)


def build_doc():
    text = (
        "Rainwater harvesting\r"
        "A storage tank collects runoff.\r\f"
        "Maintenance is simple.\r"
    )
    ccp = len(text)
    word = bytearray(1024 + ccp * 2)
    struct.pack_into("<H", word, 0, 0xA5EC)
    struct.pack_into("<H", word, 2, 0x00C1)
    struct.pack_into("<H", word, 0x0A, 0x1200)  # fWhichTblStm | fExtChar
    struct.pack_into("<H", word, 0x0C, 0x00BF)
    struct.pack_into("<H", word, 32, 0x000E)
    struct.pack_into("<H", word, 62, 0x0016)
    struct.pack_into("<i", word, 76, ccp)
    struct.pack_into("<H", word, 152, 0x005D)
    struct.pack_into("<I", word, 418, 0)
    struct.pack_into("<I", word, 422, 21)
    encoded = text.encode("utf-16le")
    word[1024 : 1024 + len(encoded)] = encoded
    clx = bytearray(25)
    clx[0] = 2
    struct.pack_into("<I", clx, 1, 16)
    struct.pack_into("<i", clx, 5, 0)
    struct.pack_into("<i", clx, 9, ccp)
    struct.pack_into("<I", clx, 15, 1024)
    return compound_file([("WordDocument", bytes(word)), ("1Table", bytes(clx))])


def _xml(text):
    return text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


def _hex_byte(value):
    return max(0, min(255, int(round(value))))


def _png(width, height, pixel):
    """An RGB PNG. pixel(x, y) returns a 3-tuple of bytes."""
    raw = bytearray()
    for y in range(height):
        raw.append(0)
        for x in range(width):
            raw.extend(pixel(x, y))

    def chunk(kind, data):
        body = kind + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body))

    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
        + chunk(b"IDAT", zlib.compress(bytes(raw)))
        + chunk(b"IEND", b"")
    )


def _pdf_color(hex_color):
    return " ".join(f"{int(hex_color[i:i + 2], 16) / 255:.3f}" for i in (0, 2, 4))


def _pdf_fill(hex_color):
    return f"{_pdf_color(hex_color)} rg\n"


def _pdf_rect(x, y, width, height):
    return f"{x:.1f} {y:.1f} {width:.1f} {height:.1f} re f\n"


def _pdf_text(text, x, y, size, hex_color):
    escaped = text.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")
    return (
        f"BT /F1 {size} Tf {_pdf_color(hex_color)} rg "
        f"1 0 0 1 {x:.1f} {y:.1f} Tm ({escaped}) Tj ET\n"
    )


# Saturated colors shared by the colorful samples. Dark enough for white text
# on the named swatches, and distinct enough to read at thumbnail size.
_SWATCHES = (
    ("Coral", "E15A4A"),
    ("Teal", "0E8A84"),
    ("Gold", "E0A100"),
    ("Iris", "5B4BDB"),
    ("Fern", "2E8B57"),
    ("Sky", "2F6FBF"),
)


def _poster_page():
    width, height = LETTER
    parts = [_pdf_fill("14324F"), _pdf_rect(0, 0, width, height)]
    band = width / len(_SWATCHES)
    for index, (_, color) in enumerate(_SWATCHES):
        parts.append(_pdf_fill(color))
        parts.append(_pdf_rect(index * band, height - 44, band, 44))
    parts.append(_pdf_text("Color Studio", 40, 690, 36, "FFFFFF"))
    parts.append(_pdf_text("A gallery sample with flat color", 40, 658, 14, "D6E4F0"))
    labels = (("24", "Coral"), ("18", "Teal"), ("31", "Gold"), ("12", "Iris"))
    card_colors = ("E15A4A", "0E8A84", "E0A100", "5B4BDB")
    # Gold is light; its label stays dark so it stays readable.
    card_ink = ("FFFFFF", "FFFFFF", "3A2A00", "FFFFFF")
    for index, ((number, name), color, ink) in enumerate(zip(labels, card_colors, card_ink)):
        x = 36 + index * 144
        parts.append(_pdf_fill(color))
        parts.append(_pdf_rect(x, 470, 128, 156))
        parts.append(_pdf_text(number, x + 36, 560, 28, ink))
        parts.append(_pdf_text(name, x + 28, 512, 14, ink))
    parts.append(_pdf_text("This week", 40, 430, 14, "FFFFFF"))
    bars = (
        ("North", 430, "E15A4A"),
        ("South", 300, "0E8A84"),
        ("East", 470, "E0A100"),
        ("West", 220, "5B4BDB"),
        ("Lake", 380, "2E8B57"),
    )
    for index, (name, bar, color) in enumerate(bars):
        y = 384 - index * 34
        parts.append(_pdf_text(name, 40, y + 4, 11, "D6E4F0"))
        parts.append(_pdf_fill(color))
        parts.append(_pdf_rect(110, y, bar, 20))
    for index, (_, color) in enumerate(_SWATCHES):
        parts.append(_pdf_fill(color))
        parts.append(_pdf_rect(36 + index * 92, 48, 80, 52))
    return "".join(parts).encode("latin-1")


def _seasons_page():
    width, height = LETTER
    parts = [_pdf_fill("F6F1E7"), _pdf_rect(0, 0, width, height)]
    parts.append(_pdf_text("Seasons", 40, height - 78, 32, "14324F"))
    panels = (
        ("Spring", "1F8A5B", "FFFFFF", 36, 380),
        ("Summer", "E0A100", "3A2A00", 314, 380),
        ("Autumn", "E15A4A", "FFFFFF", 36, 92),
        ("Winter", "2F6FBF", "FFFFFF", 314, 92),
    )
    for name, color, ink, x, y in panels:
        parts.append(_pdf_fill(color))
        parts.append(_pdf_rect(x, y, 262, 272))
        parts.append(_pdf_text(name, x + 24, y + 220, 22, ink))
    return "".join(parts).encode("latin-1")


def build_colorful_pdf():
    return build_pdf(
        [
            ("Color", LETTER, None, 0, _poster_page()),
            ("Seasons", LETTER, None, 0, _seasons_page()),
        ],
        # Bookmarks, so the example's Outline button has something to show.
        outline=[
            ("Color Studio", 0, [("Swatches", 0, None)]),
            ("Seasons", 1, None),
        ],
    )


def _bands_png():
    colors = [tuple(int(color[i:i + 2], 16) for i in (0, 2, 4)) for _, color in _SWATCHES]
    width, height, band = 480, 140, 480 // len(colors)

    def pixel(x, y):
        return colors[min(x // band, len(colors) - 1)]

    return _png(width, height, pixel)


def _shaded_cell(text, fill, color="1A1A1A", bold=False, width=2200):
    run = docx_run(text, bold=bold, color=color, size=22)
    return (
        f'<w:tc><w:tcPr><w:tcW w:w="{width}" w:type="dxa"/>'
        f'<w:shd w:val="clear" w:color="auto" w:fill="{fill}"/></w:tcPr>'
        f"{para(run)}</w:tc>"
    )


def build_colorful_docx():
    page_break = '<w:p><w:r><w:br w:type="page"/></w:r></w:p>'
    banner = (
        '<w:p><w:pPr><w:shd w:val="clear" w:color="auto" w:fill="14324F"/>'
        '<w:spacing w:before="200" w:after="120"/></w:pPr>'
        f'{docx_run("Color Studio", bold=True, color="FFFFFF", size=56)}</w:p>'
    )
    intro = para(
        docx_run(
            "Flat color for the example gallery: a banner, a picture and a table.",
            color="14324F",
            size=22,
        )
    )
    header = (
        "<w:tr>"
        + _shaded_cell("Color", "14324F", color="FFFFFF", bold=True)
        + _shaded_cell("Sample", "14324F", color="FFFFFF", bold=True, width=3200)
        + _shaded_cell("Share", "14324F", color="FFFFFF", bold=True, width=1600)
        + "</w:tr>"
    )
    body_rows = "".join(
        "<w:tr>"
        + _shaded_cell(name, color, color="FFFFFF" if color != "E0A100" else "3A2A00", bold=True)
        + _shaded_cell(note, "F6F1E7", width=3200)
        + _shaded_cell(share, "FFF4E0", width=1600)
        + "</w:tr>"
        for name, color, note, share in (
            ("Coral", "E15A4A", "Market stall", "24"),
            ("Teal", "0E8A84", "Harbor booth", "18"),
            ("Gold", "E0A100", "Grain sacks", "31"),
            ("Iris", "5B4BDB", "Dyed cloth", "12"),
            ("Fern", "2E8B57", "Herb crates", "16"),
            ("Sky", "2F6FBF", "Paper kites", "9"),
        )
    )
    table_xml = (
        '<w:tbl><w:tblPr><w:tblW w:w="9000" w:type="dxa"/></w:tblPr>'
        f"{header}{body_rows}</w:tbl>"
    )
    callouts = []
    for name, color, ink, sentence in (
        ("Spring", "1F8A5B", "FFFFFF", "Green rows open the square."),
        ("Summer", "E0A100", "3A2A00", "Gold light on the grain."),
        ("Autumn", "E15A4A", "FFFFFF", "Coral awnings along the street."),
        ("Winter", "2F6FBF", "FFFFFF", "Blue paper over the stalls."),
    ):
        callouts.append(
            '<w:p><w:pPr><w:shd w:val="clear" w:color="auto" w:fill="%s"/>'
            '<w:spacing w:before="160" w:after="160"/></w:pPr>'
            "%s%s</w:p>"
            % (
                color,
                docx_run(name, bold=True, color=ink, size=32),
                docx_run("  " + sentence, color=ink, size=22),
            )
        )
    body = "".join(
        [
            banner,
            intro,
            image("rIdImg", 5486400, 1600200),
            para(docx_run("")),
            table_xml,
            page_break,
            para(docx_run("Seasons", bold=True, color="14324F", size=48), style="Heading1"),
            *callouts,
            '<w:sectPr><w:pgSz w:w="12240" w:h="15840"/>'
            '<w:pgMar w:top="1000" w:right="1000" w:bottom="1000" w:left="1000"/></w:sectPr>',
        ]
    )
    document = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<w:document xmlns:w="{W}" xmlns:r="{R}"><w:body>{body}</w:body></w:document>'
    )
    styles = (
        f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:styles xmlns:w="{W}">'
        '<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/>'
        '<w:rPr><w:sz w:val="22"/></w:rPr></w:style>'
        '<w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/>'
        '<w:basedOn w:val="Normal"/><w:pPr><w:spacing w:after="200"/></w:pPr>'
        '<w:rPr><w:b/><w:color w:val="14324F"/></w:rPr></w:style></w:styles>'
    )
    rels = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        f'<Relationship Id="rIdStyles" Type="{R}/styles" Target="styles.xml"/>'
        f'<Relationship Id="rIdImg" Type="{R}/image" Target="media/bands.png"/>'
        "</Relationships>"
    )
    root_rels = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        f'<Relationship Id="rId1" Type="{R}/officeDocument" Target="word/document.xml"/>'
        "</Relationships>"
    )
    types = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Default Extension="png" ContentType="image/png"/>'
        '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
        '<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>'
        "</Types>"
    )
    return _zip(
        [
            ("[Content_Types].xml", types),
            ("_rels/.rels", root_rels),
            ("word/document.xml", document),
            ("word/styles.xml", styles),
            ("word/_rels/document.xml.rels", rels),
            ("word/media/bands.png", _bands_png()),
        ]
    )


def _color_shape(lines, x, y, cx, cy, fill=None, text_color="FFFFFF", align="ctr", anchor="ctr"):
    """lines is a list of (text, size in hundredths of a point)."""
    paragraphs = []
    for text, size in lines:
        paragraphs.append(
            f'<a:p><a:pPr algn="{align}"/><a:r>'
            f'<a:rPr sz="{size}" b="1">'
            f'<a:solidFill><a:srgbClr val="{text_color}"/></a:solidFill></a:rPr>'
            f"<a:t>{_xml(text)}</a:t></a:r></a:p>"
        )
    if not paragraphs:
        paragraphs.append("<a:p/>")
    fill_xml = f'<a:solidFill><a:srgbClr val="{fill}"/></a:solidFill>' if fill else ""
    return (
        "<p:sp><p:spPr><a:xfrm>"
        f'<a:off x="{int(x)}" y="{int(y)}"/><a:ext cx="{int(cx)}" cy="{int(cy)}"/>'
        f"</a:xfrm>{fill_xml}</p:spPr>"
        f'<p:txBody><a:bodyPr anchor="{anchor}"/>'
        + "".join(paragraphs)
        + "</p:txBody></p:sp>"
    )


def _slide(background, shapes):
    return (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<p:sld xmlns:p="{P}" xmlns:a="{A}" xmlns:r="{NS_OFFICE}"><p:cSld>'
        f'<p:bg><p:bgPr><a:solidFill><a:srgbClr val="{background}"/></a:solidFill></p:bgPr></p:bg>'
        '<p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/></p:nvGrpSpPr><p:grpSpPr/>'
        + "".join(shapes)
        + "</p:spTree></p:cSld></p:sld>"
    )


def build_colorful_pptx():
    inch = 914400
    slide_cx, slide_cy = 12192000, 6858000
    presentation = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<p:presentation xmlns:p="{P}" xmlns:r="{NS_OFFICE}" xmlns:a="{A}">'
        f'<p:sldSz cx="{slide_cx}" cy="{slide_cy}"/>'
        '<p:sldIdLst><p:sldId id="256" r:id="rId1"/><p:sldId id="257" r:id="rId2"/></p:sldIdLst>'
        "</p:presentation>"
    )
    cards = []
    card_w = int(2.9 * inch)
    gap = int(0.2 * inch)
    left = int(0.4 * inch)
    for index, (name, color) in enumerate(_SWATCHES[:4]):
        ink = "3A2A00" if color == "E0A100" else "FFFFFF"
        cards.append(
            _color_shape(
                [(str(24 - index * 3), 3600), (name, 1600)],
                left + index * (card_w + gap),
                int(1.7 * inch),
                card_w,
                int(2.15 * inch),
                fill=color,
                text_color=ink,
            )
        )
    bars = []
    bar_colors = (
        ("North", 0.92, "E15A4A", "FFFFFF"),
        ("South", 0.66, "0E8A84", "FFFFFF"),
        ("East", 1.0, "E0A100", "3A2A00"),
        ("West", 0.5, "5B4BDB", "FFFFFF"),
        ("Lake", 0.78, "2E8B57", "FFFFFF"),
    )
    max_bar = int(12.2 * inch)
    for index, (name, fraction, color, ink) in enumerate(bar_colors):
        bars.append(
            _color_shape(
                [(name, 1400)],
                int(0.4 * inch),
                int((4.15 + index * 0.58) * inch),
                int(max_bar * fraction),
                int(0.46 * inch),
                fill=color,
                text_color=ink,
                align="l",
            )
        )
    slide1 = _slide(
        "14324F",
        [
            _color_shape(
                [("Color Studio", 4400)],
                int(0.4 * inch),
                int(0.28 * inch),
                int(12 * inch),
                int(0.7 * inch),
                text_color="FFFFFF",
                align="l",
                anchor="b",
            ),
            _color_shape(
                [("Flat color on a dark slide", 1800)],
                int(0.4 * inch),
                int(1.05 * inch),
                int(12 * inch),
                int(0.4 * inch),
                text_color="D6E4F0",
                align="l",
                anchor="t",
            ),
            *cards,
            *bars,
        ],
    )
    seasons = (
        ("Spring", "1F8A5B", "FFFFFF"),
        ("Summer", "E0A100", "3A2A00"),
        ("Autumn", "E15A4A", "FFFFFF"),
        ("Winter", "2F6FBF", "FFFFFF"),
    )
    panel_w = int(6.2 * inch)
    panel_h = int(3.2 * inch)
    origin_x = int(0.35 * inch)
    origin_y = int(0.35 * inch)
    panels = []
    for index, (name, color, ink) in enumerate(seasons):
        panels.append(
            _color_shape(
                [(name, 3200)],
                origin_x + (index % 2) * (panel_w + int(0.22 * inch)),
                origin_y + (index // 2) * (panel_h + int(0.22 * inch)),
                panel_w,
                panel_h,
                fill=color,
                text_color=ink,
            )
        )
    slide2 = _slide("F6F1E7", panels)
    types = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<Types xmlns="{CT}">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Override PartName="/ppt/presentation.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml"/>'
        "</Types>"
    )
    return _zip(
        [
            ("[Content_Types].xml", types),
            ("_rels/.rels", _rels([("rId1", "officeDocument", "ppt/presentation.xml", False)])),
            ("ppt/presentation.xml", presentation),
            ("ppt/_rels/presentation.xml.rels", _rels([
                ("rId1", "slide", "slides/slide1.xml", False),
                ("rId2", "slide", "slides/slide2.xml", False),
            ])),
            ("ppt/slides/slide1.xml", slide1),
            ("ppt/slides/slide2.xml", slide2),
        ]
    )


def _lerp(start, end, t):
    return tuple(_hex_byte(start[i] + (end[i] - start[i]) * t) for i in range(3))


def _hex_rgb(rgb):
    return "{:02X}{:02X}{:02X}".format(*rgb)


def build_colorful_xlsx():
    main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
    # Column gradients, light at the bottom of the sheet and dark on the
    # header row, where the name is drawn in white (gold uses dark text).
    families = (
        ("Coral", (255, 196, 186), (176, 42, 36)),
        ("Teal", (176, 230, 224), (8, 92, 88)),
        ("Gold", (255, 226, 150), (168, 104, 8)),
        ("Iris", (206, 198, 255), (58, 42, 168)),
        ("Fern", (186, 228, 186), (18, 96, 48)),
        ("Sky", (186, 214, 255), (20, 64, 140)),
    )
    steps = 12
    grid = []
    for row in range(steps):
        # Row 0 is the darkest step so the names sit on a strong color.
        t = 1 - row / (steps - 1)
        grid.append([(_lerp(light, dark, t), name if row == 0 else "") for name, light, dark in families])

    fonts = [
        '<font><sz val="11"/><color rgb="FF1A1A1A"/><name val="Calibri"/></font>',
        '<font><b/><sz val="12"/><color rgb="FFFFFFFF"/><name val="Calibri"/></font>',
        '<font><b/><sz val="12"/><color rgb="FF3A2A00"/><name val="Calibri"/></font>',
    ]
    fills = ['<fill><patternFill patternType="none"/></fill>']
    xfs = ['<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>']

    def style_for(rgb, font_id):
        fills.append(
            '<fill><patternFill patternType="solid">'
            f'<fgColor rgb="FF{_hex_rgb(rgb)}"/></patternFill></fill>'
        )
        xfs.append(
            f'<xf numFmtId="0" fontId="{font_id}" fillId="{len(fills) - 1}" '
            'borderId="0" xfId="0" applyFont="1" applyFill="1" applyAlignment="1">'
            '<alignment horizontal="center" vertical="center"/></xf>'
        )
        return len(xfs) - 1

    rows = []
    for row_index, row in enumerate(grid):
        cells = []
        for column, (rgb, label) in enumerate(row):
            # Gold's dark end is still warm; dark text keeps the name readable.
            font_id = 2 if row_index == 0 and column == 2 else (1 if row_index == 0 else 0)
            style = style_for(rgb, font_id)
            ref = f"{chr(ord('A') + column)}{row_index + 1}"
            if label:
                cells.append(
                    f'<c r="{ref}" s="{style}" t="inlineStr"><is><t>{_xml(label)}</t></is></c>'
                )
            else:
                cells.append(f'<c r="{ref}" s="{style}"/>')
        rows.append(f'<row r="{row_index + 1}" ht="24" customHeight="1">{"".join(cells)}</row>')
    palette = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<worksheet xmlns="{main}">'
        '<sheetFormatPr defaultRowHeight="24"/>'
        '<cols><col min="1" max="6" width="16" customWidth="1"/></cols>'
        f'<sheetData>{"".join(rows)}</sheetData></worksheet>'
    )
    season_cells = []
    for column, (name, color) in enumerate(
        (("Spring", "1F8A5B"), ("Summer", "E0A100"), ("Autumn", "E15A4A"), ("Winter", "2F6FBF"))
    ):
        rgb = tuple(int(color[i:i + 2], 16) for i in (0, 2, 4))
        font_id = 2 if color == "E0A100" else 1
        style = style_for(rgb, font_id)
        ref = f"{chr(ord('A') + column)}1"
        season_cells.append(
            f'<c r="{ref}" s="{style}" t="inlineStr"><is><t>{name}</t></is></c>'
        )
    seasons = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<worksheet xmlns="{main}">'
        '<sheetFormatPr defaultRowHeight="36"/>'
        '<cols><col min="1" max="4" width="18" customWidth="1"/></cols>'
        f'<sheetData><row r="1" ht="36" customHeight="1">{"".join(season_cells)}</row></sheetData>'
        "</worksheet>"
    )
    styles = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<styleSheet xmlns="{main}">'
        f'<fonts count="{len(fonts)}">{"".join(fonts)}</fonts>'
        f'<fills count="{len(fills)}">{"".join(fills)}</fills>'
        '<borders count="1"><border/></borders>'
        f'<cellXfs count="{len(xfs)}">{"".join(xfs)}</cellXfs>'
        "</styleSheet>"
    )
    workbook = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<workbook xmlns="{main}" xmlns:r="{NS_OFFICE}"><sheets>'
        '<sheet name="Color Studio" sheetId="1" r:id="rId1"/>'
        '<sheet name="Seasons" sheetId="2" r:id="rId2"/>'
        "</sheets></workbook>"
    )
    types = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<Types xmlns="{CT}">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
        "</Types>"
    )
    return _zip(
        [
            ("[Content_Types].xml", types),
            ("_rels/.rels", _rels([("rId1", "officeDocument", "xl/workbook.xml", False)])),
            ("xl/workbook.xml", workbook),
            ("xl/styles.xml", styles),
            ("xl/worksheets/sheet1.xml", palette),
            ("xl/worksheets/sheet2.xml", seasons),
            ("xl/_rels/workbook.xml.rels", _rels([
                ("rId1", "worksheet", "worksheets/sheet1.xml", False),
                ("rId2", "worksheet", "worksheets/sheet2.xml", False),
                ("rId3", "styles", "styles.xml", False),
            ])),
        ]
    )


def main():
    sample = build_pdf(
        [
            ("Page 1", LETTER, COLORS[0], 0),
            ("Page 2", A5, COLORS[1], 0),
            ("Page 3", LANDSCAPE, COLORS[2], 0),
        ]
    )
    rotated = build_pdf([("Rotated", LETTER, COLORS[0], 90)])
    corrupt = b"%PDF-1.4\n" + bytes(range(256)) * 4
    article = build_text_pdf(article_pages())
    docx = build_docx()
    pptx = build_pptx()
    xlsx = build_xlsx()
    doc = build_doc()
    formats_xlsx = build_formats_xlsx()
    encrypted_xlsx = compound_file([("EncryptedPackage", b"\x00")])
    outline_pdf = build_pdf(
        [
            ("Start", LETTER, COLORS[0], 0),
            ("Middle", LETTER, COLORS[1], 0),
            ("Detail", LETTER, COLORS[2], 0),
        ],
        outline=[
            ("Start", 0, []),
            ("Middle", 1, [("Detail", 2, [])]),
            ("Loose", None, []),
        ],
    )

    for directory in OUTPUTS:
        directory.mkdir(parents=True, exist_ok=True)
        (directory / "sample.pdf").write_bytes(sample)
        (directory / "rotated.pdf").write_bytes(rotated)
        (directory / "corrupt.pdf").write_bytes(corrupt)
        (directory / "article.pdf").write_bytes(article)
        (directory / "sample.docx").write_bytes(docx)
        (directory / "sample.pptx").write_bytes(pptx)
        (directory / "sample.xlsx").write_bytes(xlsx)
        (directory / "sample.doc").write_bytes(doc)
        (directory / "encrypted.xlsx").write_bytes(encrypted_xlsx)
        (directory / "formats.xlsx").write_bytes(formats_xlsx)
        (directory / "outline.pdf").write_bytes(outline_pdf)
        (directory / "colorful.pdf").write_bytes(build_colorful_pdf())
        (directory / "colorful.docx").write_bytes(build_colorful_docx())
        (directory / "colorful.pptx").write_bytes(build_colorful_pptx())
        (directory / "colorful.xlsx").write_bytes(build_colorful_xlsx())
        encrypted = directory / "encrypted.pdf"
        # qpdf uses a random salt, so keep an existing file to avoid churn.
        if encrypted.exists():
            pass
        elif shutil.which("qpdf"):
            subprocess.run(
                [
                    "qpdf",
                    "--encrypt",
                    "secret",
                    "owner-secret",
                    "256",
                    "--",
                    str(directory / "sample.pdf"),
                    str(encrypted),
                ],
                check=True,
            )
        else:
            print("warning: qpdf not found; encrypted.pdf not regenerated", file=sys.stderr)
        print(f"wrote fixtures to {directory.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
