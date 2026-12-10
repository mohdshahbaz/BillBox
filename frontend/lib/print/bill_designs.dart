/// Bill designs for the Windows and Linux app, ported from the Mac and iPhone "Marg style" file (PrintMarg.swift):
/// Marg (a Marg ERP bill), Busy (a tax invoice with the full grid) and Bizom (a distribution bill). Each uses the same
/// half-A4 sheet, row heights and page breaks as the classic BillBox design in invoice_pdf.dart, so pagination is the same.
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../state/app_state.dart' show Json;
import 'invoice_pdf.dart' show Geo;

/// The design the company chose in Settings › Printing › Bill design: classic, marg, busy or bizom.
String billStyle(Json co) {
  final s = '${co['print_style'] ?? ''}';
  return s == 'marg' || s == 'busy' || s == 'bizom' ? s : 'classic';
}

/// Key and title of each design, as the Mac and iPhone list them.
const billDesigns = <(String, String)>[
  ('classic', 'BillBox (clean, modern)'),
  ('marg', 'Marg style (like a Marg ERP bill)'),
  ('busy', 'Busy style (tax invoice with full grid)'),
  ('bizom', 'Bizom style (distribution bill with scheme savings)'),
];

final _money = NumberFormat.decimalPatternDigits(locale: 'en_IN', decimalDigits: 2);
num _n(dynamic v) => v is num ? v : (num.tryParse('${v ?? ''}') ?? 0);
String _m(dynamic v) => _money.format(_n(v));
String _str(Json m, String k) => '${m[k] ?? ''}';
String _cut(String s, int max) => s.length <= max ? s : '${s.substring(0, max - 2)}..';
String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1).toLowerCase();
String _dmy(String d) => d.length >= 10 ? '${d.substring(8, 10)}-${d.substring(5, 7)}-${d.substring(0, 4)}' : d;
String _firm(Json co) => _str(co, 'company_name').isEmpty ? _str(co, 'name') : _str(co, 'company_name');
String _docTitle(Json inv) => _str(inv, 'doc_title').isEmpty ? 'GST INVOICE' : _str(inv, 'doc_title');
String _taxTitle(Json inv) => _docTitle(inv) == 'GST INVOICE' ? 'TAX INVOICE' : _docTitle(inv);

String _qty(Json l) {
  final q = _n(l['qty']).toInt(), f = _n(l['free_qty']).toInt(), ppb = _n(l['pcs_per_box']).toInt();
  var s = '$q';
  if (ppb > 1 && q >= ppb) s = '$q (${q ~/ ppb}B${q % ppb > 0 ? '+${q % ppb}' : ''})';
  if (f > 0) s += ' +${f}F';
  return s;
}

class _Ink {
  final PdfColor accent;
  final PdfColor band;
  _Ink(this.accent, this.band);
}

_Ink _inkFor(String style) => switch (style) {
      'busy' => _Ink(PdfColors.black, PdfColors.grey200),
      'bizom' => _Ink(PdfColor.fromInt(0xFF006B73), PdfColor.fromInt(0xFFDBF2F2)),
      _ => _Ink(PdfColor.fromInt(0xFF1A1A80), PdfColor.fromInt(0xFFBFF2F7)),
    };

pw.TextStyle _ts(double size, {bool bold = false, PdfColor? color}) => pw.TextStyle(
      fontSize: size,
      fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
      color: color,
    );

pw.Widget _t(String s, double size, {bool bold = false, PdfColor? color, bool right = false, bool center = false}) =>
    pw.Text(
      s,
      style: _ts(size, bold: bold, color: color),
      maxLines: 1,
      textAlign: right ? pw.TextAlign.right : (center ? pw.TextAlign.center : pw.TextAlign.left),
    );

/// The party's lines under the name: (text, bold). The GSTIN line is always there, bold.
List<(String, bool)> _partyLines(Json inv) {
  final out = <(String, bool)>[];
  final addr = _str(inv, 'party_address').trim();
  if (addr.isNotEmpty) out.add((addr, false));
  if (_str(inv, 'party_state').isNotEmpty) out.add(('State code : ${_str(inv, 'party_state')}', false));
  final phone = _str(inv, 'party_phone').trim();
  if (phone.isNotEmpty) out.add(('Ph.No. : $phone', false));
  out.add(('GSTIN : ${_str(inv, 'party_gstin').isEmpty ? 'Unregistered' : _str(inv, 'party_gstin')}', true));
  return out;
}

String _party(Json inv) => _str(inv, 'party_name').isEmpty ? 'Cash customer' : _str(inv, 'party_name');

// ---------------------------------------------------------------- columns

class _C {
  final String head;
  final double? w; // null = takes the rest of the line
  final bool right, center;
  const _C(this.head, this.w, {this.right = false, this.center = false});
}

List<_C> _columns(String style) => switch (style) {
      'busy' => const [
          _C('S.N.', 20, center: true), _C('Description of Goods', null), _C('HSN/SAC', 40, center: true),
          _C('Qty', 60, right: true), _C('MRP', 32, right: true), _C('Price', 34, right: true),
          _C('Disc %', 24, right: true), _C('GST %', 22, right: true), _C('Amount', 50, right: true),
        ],
      'bizom' => const [
          _C('#', 16, center: true), _C('SKU', null), _C('MRP', 32, right: true), _C('Qty C/P', 60, right: true),
          _C('Free', 24, right: true), _C('Rate', 34, right: true), _C('Gross', 46, right: true),
          _C('Sch. Disc', 40, right: true), _C('Tax %', 24, right: true), _C('Net Amt', 50, right: true),
        ],
      _ => const [
          _C('Sn.', 16, center: true), _C('Product', null), _C('HSN', 40, center: true),
          _C('Qty', 60, right: true), _C('MRP', 32, right: true), _C('Rate', 34, right: true),
          _C('Dis %', 24, right: true), _C('GST %', 22, right: true), _C('Amount', 50, right: true),
        ],
    };

List<String> _values(String style, int no, Json l) {
  final name = _cut('${l['item_name'] ?? ''}', 58);
  if (style == 'bizom') {
    final gross = _n(l['qty']) * _n(l['rate']);
    return [
      '$no', name, _m(l['mrp']), '${_n(l['qty']).toInt()}', '${_n(l['free_qty']).toInt()}', _m(l['rate']),
      _m(gross), _m(gross - _n(l['taxable'])), '${_n(l['gst_rate'])}', _m(l['amount']),
    ];
  }
  final disc = _n(l['disc_pct']) > 0 ? '${_n(l['disc_pct'])}' : '';
  return ['$no', name, '${l['hsn'] ?? ''}', _qty(l), _m(l['mrp']), _m(l['rate']), disc, '${_n(l['gst_rate'])}', _m(l['amount'])];
}

// ---------------------------------------------------------------- building blocks

pw.BoxDecoration _rightRule() =>
    pw.BoxDecoration(border: pw.Border(right: pw.BorderSide(width: .3, color: PdfColors.grey500)));

pw.Widget _cell(String t, _C c, double h, {bool bold = false}) {
  final child = pw.Container(
    width: c.w,
    height: h,
    padding: const pw.EdgeInsets.symmetric(horizontal: 2.5),
    decoration: _rightRule(),
    alignment: c.right ? pw.Alignment.centerRight : (c.center ? pw.Alignment.center : pw.Alignment.centerLeft),
    child: pw.Text(t, style: _ts(7, bold: bold), maxLines: 1),
  );
  return c.w == null ? pw.Expanded(child: child) : child;
}

pw.Widget _line(List<String> v, List<_C> cols, double h, {bool bold = false, PdfColor? fill, bool heavy = false}) =>
    pw.Container(
      height: h,
      decoration: pw.BoxDecoration(
        color: fill,
        border: pw.Border(bottom: pw.BorderSide(width: heavy ? .6 : .3, color: PdfColors.grey500)),
      ),
      child: pw.Row(children: [for (var i = 0; i < cols.length; i++) _cell(v[i], cols[i], h, bold: bold)]),
    );

pw.Widget _rule() => pw.Container(height: .8, color: PdfColors.black);

pw.Widget _vRule(double h) => pw.Container(width: .8, height: h, color: PdfColors.black);

pw.Widget _pad(pw.Widget child, {double h = 3, double v = 2}) =>
    pw.Padding(padding: pw.EdgeInsets.symmetric(horizontal: h, vertical: v), child: child);

// ---------------------------------------------------------------- headers (first page: 76 pt; later pages: 30 pt)

/// Marg: firm on the left, party beside it; then GSTIN and the title box with the copy name, and the bill details.
pw.Widget _margHead(Json inv, Json co, String copy, int page, int pages, _Ink ink) {
  final isNote = _str(inv, 'doc_title') == 'DEBIT NOTE';
  return pw.SizedBox(
    height: Geo.headFirst,
    child: pw.Column(children: [
      pw.SizedBox(
        height: 52,
        child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Expanded(
            flex: 11,
            child: _pad(pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              _t(_cut(_firm(co), 48), 13, bold: true, color: ink.accent),
              if (_str(co, 'company_address').isNotEmpty) _t(_str(co, 'company_address'), 7, color: ink.accent),
              if (_str(co, 'company_phone').isNotEmpty) _t('Phone : ${_str(co, 'company_phone')}', 7.5, color: ink.accent),
            ]), h: 5, v: 3),
          ),
          _vRule(52),
          pw.Expanded(
            flex: 10,
            child: _pad(pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              _t('${isNote ? 'Supplier: ' : 'M/s '}${_party(inv)}', 10.5, bold: true),
              for (final l in _partyLines(inv).take(4)) _t(l.$1, 7.5, bold: l.$2),
            ]), h: 5, v: 3),
          ),
        ]),
      ),
      _rule(),
      pw.SizedBox(
        height: 23,
        child: pw.Row(children: [
          pw.Expanded(
            flex: 11,
            child: _pad(_t('GSTIN : ${_str(co, 'company_gstin')}    State code : ${_str(co, 'state_code')}', 7,
                bold: true, color: ink.accent)),
          ),
          pw.Container(
            width: 150,
            height: 23,
            color: ink.band,
            child: pw.Column(mainAxisAlignment: pw.MainAxisAlignment.center, children: [
              _t(_docTitle(inv), 12, bold: true, center: true),
              _t(copy, 5.5, bold: true, center: true),
            ]),
          ),
          pw.Expanded(
            flex: 10,
            child: _pad(pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              _t('Invoice No. : ${_str(inv, 'invoice_no')}', 7.5, bold: true),
              _t('Date : ${_dmy(_str(inv, 'date'))}', 7.5, bold: true),
              if (pages > 1) _t('Page ${page + 1} of $pages', 6.5),
            ])),
          ),
        ]),
      ),
    ]),
  );
}

/// Busy: a title bar with the copy and page, the firm centred, then Billed to | the bill's details.
pw.Widget _busyHead(Json inv, Json co, String copy, int page, int pages, _Ink ink) {
  final details = <(String, String)>[
    ('Invoice No.', _str(inv, 'invoice_no')),
    ('Dated', _dmy(_str(inv, 'date'))),
    ('Place of Supply', _str(inv, 'party_state').isEmpty ? _str(co, 'state_code') : _str(inv, 'party_state')),
  ];
  return pw.SizedBox(
    height: Geo.headFirst,
    child: pw.Column(children: [
      pw.Container(
        height: 13,
        color: ink.band,
        padding: const pw.EdgeInsets.symmetric(horizontal: 6),
        child: pw.Row(children: [
          pw.Expanded(child: _t(copy, 6, bold: true)),
          pw.Expanded(child: _t(_taxTitle(inv), 10, bold: true, center: true)),
          pw.Expanded(child: _t(pages > 1 ? 'Page ${page + 1} of $pages' : '', 6.5, right: true)),
        ]),
      ),
      _rule(),
      pw.SizedBox(
        height: 34,
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.center, children: [
          _t(_cut(_firm(co), 48), 13, bold: true, center: true, color: ink.accent),
          if (_str(co, 'company_address').isNotEmpty) _t(_str(co, 'company_address'), 7, center: true),
          _t(
            [
              if (_str(co, 'company_phone').isNotEmpty) 'Phone : ${_str(co, 'company_phone')}',
              if (_str(co, 'company_gstin').isNotEmpty) 'GSTIN : ${_str(co, 'company_gstin')}',
            ].join('   ·   '),
            7,
            bold: true,
            center: true,
          ),
        ]),
      ),
      _rule(),
      pw.SizedBox(
        height: 26,
        child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Expanded(
            flex: 11,
            child: _pad(pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              _t('Billed to :', 6.5),
              _t(_party(inv), 8.5, bold: true),
              for (final l in _partyLines(inv).take(1)) _t(l.$1, 6.5),
            ]), h: 5, v: 2),
          ),
          _vRule(26),
          pw.Expanded(
            flex: 9,
            child: _pad(pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              for (final d in details) _t('${d.$1} : ${d.$2}', 6.5),
            ]), h: 5, v: 2),
          ),
        ]),
      ),
    ]),
  );
}

/// Bizom: the distributor and the title on one band; the outlet with salesman, beat and payment on the next.
pw.Widget _bizomHead(Json inv, Json co, String copy, int page, int pages, _Ink ink) {
  final details = <String>[
    if (!inv.containsKey('doc_line') || _str(inv, 'doc_line').isEmpty) ...[
      'Salesman : ${_str(inv, 'salesman_name').isEmpty ? '-' : _str(inv, 'salesman_name')}',
      if (_str(inv, 'route_name').isNotEmpty) 'Beat : ${_str(inv, 'route_name')}',
      'Payment : ${_cap(_str(inv, 'pay_mode'))}',
    ] else
      'Ref : ${_str(inv, 'doc_line')}',
  ];
  return pw.SizedBox(
    height: Geo.headFirst,
    child: pw.Column(children: [
      pw.SizedBox(
        height: 40,
        child: pw.Container(
          color: ink.band,
          child: pw.Row(children: [
            pw.Expanded(
              child: _pad(pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                _t(_cut(_firm(co), 48), 12, bold: true, color: ink.accent),
                if (_str(co, 'company_address').isNotEmpty) _t(_str(co, 'company_address'), 6.8),
                _t(
                  [
                    if (_str(co, 'company_gstin').isNotEmpty) 'GSTIN ${_str(co, 'company_gstin')}',
                    if (_str(co, 'company_phone').isNotEmpty) 'Ph ${_str(co, 'company_phone')}',
                  ].join('  ·  '),
                  6.8,
                ),
              ]), h: 8, v: 2),
            ),
            pw.SizedBox(
              width: 200,
              child: _pad(pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
                _t(_taxTitle(inv), 12, bold: true, color: ink.accent, right: true),
                _t('Invoice No. ${_str(inv, 'invoice_no')}  ·  ${_dmy(_str(inv, 'date'))}', 7.5, bold: true, right: true),
                _t(copy + (pages > 1 ? '  ·  Page ${page + 1}/$pages' : ''), 5.8, right: true),
              ]), h: 8, v: 2),
            ),
          ]),
        ),
      ),
      _rule(),
      pw.SizedBox(
        height: 35,
        child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Expanded(
            child: _pad(pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              _t('${_str(inv, 'doc_title') == 'DEBIT NOTE' ? 'SUPPLIER' : 'OUTLET'}  ${_party(inv)}', 8.5, bold: true),
              _t(_partyLines(inv).take(3).map((l) => l.$1).join('  ·  '), 6.6),
            ]), h: 8, v: 2),
          ),
          pw.SizedBox(
            width: 200,
            child: _pad(pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              for (final d in details.take(3)) _t(d, 6.6),
            ]), h: 8, v: 2),
          ),
        ]),
      ),
    ]),
  );
}

pw.Widget _firstHead(String style, Json inv, Json co, String copy, int page, int pages, _Ink ink) => switch (style) {
      'busy' => _busyHead(inv, co, copy, page, pages, ink),
      'bizom' => _bizomHead(inv, co, copy, page, pages, ink),
      _ => _margHead(inv, co, copy, page, pages, ink),
    };

/// Later pages: a short line with the firm, bill number and copy name (30 pt).
pw.Widget _laterHead(Json inv, Json co, String copy, _Ink ink) => pw.SizedBox(
      height: Geo.headNext,
      child: pw.Column(children: [
        pw.Expanded(
          child: _pad(
            pw.Row(children: [
              _t(_cut(_firm(co), 40), 8, bold: true, color: ink.accent),
              pw.Spacer(),
              _t('Invoice No. ${_str(inv, 'invoice_no')}  ·  ${_dmy(_str(inv, 'date'))}  ·  continued', 7),
              pw.Spacer(),
              _t(copy, 6, bold: true),
            ]),
            h: 5,
            v: 3,
          ),
        ),
        _rule(),
      ]),
    );

// ---------------------------------------------------------------- totals and footer

pw.Widget _tline(String a, String b, {bool big = false}) => pw.Container(
      height: big ? 16 : 10,
      margin: big ? const pw.EdgeInsets.only(top: 2) : null,
      padding: const pw.EdgeInsets.symmetric(horizontal: 3),
      decoration: big ? pw.BoxDecoration(color: PdfColors.grey200, border: pw.Border.all(width: .6)) : null,
      child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
        _t(a, big ? 8 : 7, bold: big),
        _t(b, big ? 8 : 7, bold: big, right: true),
      ]),
    );

/// The totals beside the bottom of the table, on the last sheet of each copy only.
pw.Widget _totals(Json inv) {
  final lines = (inv['lines'] as List).cast<Json>();
  num sum(String k) => lines.fold<num>(0, (a, l) => a + _n(l[k]));
  final inter = _str(inv, 'supply') == 'INTER';
  final total = _n(inv['total']), paid = _n(inv['paid']), disc = _n(inv['discount']);
  return pw.Container(
    height: Geo.totals,
    decoration: pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(width: .6))),
    padding: const pw.EdgeInsets.all(4),
    child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      pw.Expanded(child: pw.SizedBox()),
      pw.SizedBox(
        width: 230,
        child: pw.Column(children: [
          _tline('Taxable value', _m(sum('taxable'))),
          if (disc > 0) _tline('Discount', _m(disc)),
          if (inter) _tline('IGST', _m(sum('igst'))),
          if (!inter) _tline('CGST', _m(sum('cgst'))),
          if (!inter) _tline('SGST', _m(sum('sgst'))),
          if (paid > 0 && paid < total - .005) _tline('Received', _m(paid)),
          if (paid > 0 && paid < total - .005) _tline('Balance', _m(total - paid)),
          _tline('GRAND TOTAL', _m(total), big: true),
        ]),
      ),
    ]),
  );
}

pw.Widget _footer(Json co, String copy, int page, int pages) => pw.SizedBox(
      height: Geo.foot,
      child: pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 2),
        decoration: pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(width: .6))),
        child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Expanded(flex: 3, child: pw.Text(_str(co, 'invoice_terms'), style: _ts(6), maxLines: 2)),
          pw.Expanded(
            flex: 3,
            child: pw.Column(children: [
              _t(copy, 7.5, bold: true, center: true),
              _t('Page ${page + 1} of $pages', 6.5, center: true),
            ]),
          ),
          pw.SizedBox(
            width: 150,
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
              _t('For ${_cut(_firm(co), 34)}', 6.5, right: true),
              pw.SizedBox(height: 4),
              _t('Authorised signatory', 6, right: true),
            ]),
          ),
        ]),
      ),
    );

// ---------------------------------------------------------------- the sheet

/// One half-A4 sheet in the chosen design. Same arguments as the classic _sheet in invoice_pdf.dart.
pw.Widget designSheet(Json inv, Json co, String copy, List<Json> rows, int startNo, int page, int pages,
    {required String style}) {
  final first = page == 0, last = page == pages - 1;
  final ink = _inkFor(style);
  final cols = _columns(style);
  return pw.Container(
    width: Geo.w,
    height: Geo.h,
    padding: pw.EdgeInsets.all(Geo.m),
    child: pw.Container(
      decoration: pw.BoxDecoration(border: pw.Border.all(width: 1)),
      child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        first ? _firstHead(style, inv, co, copy, page, pages, ink) : _laterHead(inv, co, copy, ink),
        _line([for (final c in cols) c.head], cols, Geo.tableHead, bold: true, fill: ink.band, heavy: true),
        for (var i = 0; i < rows.length; i++) _line(_values(style, startNo + i + 1, rows[i]), cols, Geo.rowH),
        pw.Spacer(),
        if (last) _totals(inv),
        _footer(co, copy, page, pages),
      ]),
    ),
  );
}
