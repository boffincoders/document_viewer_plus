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
