import 'dart:convert';
import 'dart:typed_data';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:intl/intl.dart';
import 'package:saf_stream/saf_stream.dart';
import 'package:saf_util/saf_util.dart';
import 'package:shared_preferences/shared_preferences.dart';

// PDF and Sharing
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: Colors.blueGrey,
        brightness: Brightness.light,
      ),
      home: const RootWrapper(),
    );
  }
}

/* ================= ROOT WRAPPER ================= */

class RootWrapper extends StatefulWidget {
  const RootWrapper({super.key});

  @override
  State<RootWrapper> createState() => _RootWrapperState();
}

class _RootWrapperState extends State<RootWrapper> {
  bool _isLoading = true;
  String? _savedUri;

  @override
  void initState() {
    super.initState();
    _initApp();
  }

  Future<void> _initApp() async {
    final prefs = await SharedPreferences.getInstance();
    final uri = prefs.getString('saved_folder_uri');

    if (uri != null) {
      try {
        await SafUtil().list(uri);
        _savedUri = uri;
      } catch (e) {
        _savedUri = null;
      }
    }

    if (mounted) {
      setState(() {
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(
        backgroundColor: Color(0xFF263238),
        body: Center(child: CircularProgressIndicator(color: Colors.white)),
      );
    }

    if (_savedUri != null) {
      return TradingTrackerPage(folderUri: _savedUri!);
    } else {
      return const FolderPickerPage();
    }
  }
}

/* ================= FOLDER PICKER ================= */

class FolderPickerPage extends StatefulWidget {
  const FolderPickerPage({super.key});

  @override
  State<FolderPickerPage> createState() => _FolderPickerPageState();
}

class _FolderPickerPageState extends State<FolderPickerPage> {
  Future<void> _pickNewFolder() async {
    final pickedDir = await SafUtil().pickDirectory(persistablePermission: true);
    if (pickedDir != null) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('saved_folder_uri', pickedDir.uri);
      if (mounted) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => TradingTrackerPage(folderUri: pickedDir.uri)),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {

    return Scaffold(
      body: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.blueGrey.shade800, Colors.blueGrey.shade900],
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.account_balance_wallet, size: 60, color: Colors.white),
            const SizedBox(height: 24),
            const Text("T-Sheet Pro", style: TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.bold)),
            const Text("Fully Manual Ledger", style: TextStyle(color: Colors.white70, fontSize: 14)),
            const SizedBox(height: 48),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.blueGrey.shade900),
              icon: const Icon(Icons.folder_open),
              label: const Text("Select Storage Folder", style: TextStyle(fontWeight: FontWeight.bold)),
              onPressed: _pickNewFolder,
            ),
          ],
        ),
      ),
    );
  }
}

/* ================= MAIN PAGE ================= */

class TradingTrackerPage extends StatefulWidget {
  final String folderUri;
  const TradingTrackerPage({super.key, required this.folderUri});
  @override
  State<TradingTrackerPage> createState() => _TradingTrackerPageState();
}

class _TradingTrackerPageState extends State<TradingTrackerPage> {
  final morningCapCtrl = TextEditingController();
  final noteCtrl = TextEditingController();
  final manualProfitCtrl = TextEditingController();
  final manualLossCtrl = TextEditingController();
  final myShareCtrl = TextEditingController();
  final partnerShareCtrl = TextEditingController();
  final scriptCtrl = TextEditingController(); // NEW: Script Name

  // NEW: Trade Status Options
  final List<String> statusOptions = ["Target 1", "Target 2", "Target 3", "SL Hit", "SL Not Active", "Cost to Cost"];
  String? selectedStatus; // Current selection

  final ScrollController _historyScrollController = ScrollController();

  final SafUtil saf = SafUtil();
  final SafStream safStream = SafStream();
  final dateFormatter = DateFormat('dd MMM yyyy');
  final monthFormatter = DateFormat('MMM-yyyy');
  final numFormat = NumberFormat.decimalPattern('en_IN');
  String selectedReportYear = DateTime.now().year.toString();
  String selectedReportMonth = "All";

  List<String> availableYears = [];
  List<String> availableMonths = [];

  DateTime selectedDate = DateTime.now();
  List<Map<String, dynamic>> allTrades = [];
  final Set<String> _selectedDayKeys = {}; // For bulk delete

  double profit = 0, loss = 0, charges = 0, partnerShare = 0, myNetShare = 0;

  late Timer _timer;
  String _currentTime = "";

  @override
  void initState() {
    super.initState();
    if (selectedDate.weekday == DateTime.saturday) {
      selectedDate = selectedDate.subtract(const Duration(days: 1));
    } else if (selectedDate.weekday == DateTime.sunday) {
      selectedDate = selectedDate.subtract(const Duration(days: 2));
    }
    _loadAllTrades();
    _updateTime();
    _timer = Timer.periodic(const Duration(seconds: 1), (Timer t) => _updateTime());
  }

  void _updateTime() => setState(() => _currentTime = DateFormat('hh:mm:ss a').format(DateTime.now()));

  @override
  void dispose() {
    _timer.cancel();
    morningCapCtrl.dispose();
    noteCtrl.dispose();
    manualProfitCtrl.dispose();
    manualLossCtrl.dispose();
    myShareCtrl.dispose();
    partnerShareCtrl.dispose();
    scriptCtrl.dispose(); // Dispose scriptCtrl
    _historyScrollController.dispose();
    super.dispose();
  }

  void _hideKeyboard() => FocusScope.of(context).unfocus();

  void _resetAll() {
    morningCapCtrl.clear();
    noteCtrl.clear();
    manualProfitCtrl.clear();
    manualLossCtrl.clear();
    myShareCtrl.clear();
    partnerShareCtrl.clear();
    scriptCtrl.clear(); // Clear script
    setState(() {
      profit = 0; loss = 0; charges = 0; partnerShare = 0; myNetShare = 0;
      selectedStatus = null; // Reset status
      _selectedDayKeys.clear();
    });
    _hideKeyboard();
  }
  void _prepareYearAndMonthLists() {
    final Set<String> years = {};
    final Set<String> months = {};

    for (var t in allTrades) {
      final date = DateTime.parse(t['date']);
      years.add(date.year.toString());

      if (date.year.toString() == selectedReportYear) {
        months.add(monthFormatter.format(date));
      }
    }

    availableYears = years.toList()..sort();
    availableMonths = ["All", ...months.toList()..sort()];
  }
  String _getDayWithSuffix(int day) {
    if (day >= 11 && day <= 13) return '${day}th';
    switch (day % 10) {
      case 1: return '${day}st';
      case 2: return '${day}nd';
      case 3: return '${day}rd';
      default: return '${day}th';
    }
  }
  Widget _buildActionIcon(String assetPath, IconData fallback, VoidCallback onTap) {
    return IconButton(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      constraints: const BoxConstraints(),
      icon: Image.asset(
          assetPath,
          width: 24,
          height: 24,
          errorBuilder: (c, e, s) => Icon(fallback, size: 24, color: Colors.white)
      ),
      onPressed: onTap,
    );
  }
  void _calculate({String? source}) {
    if (source == 'profit' && manualProfitCtrl.text.isNotEmpty) {
      manualLossCtrl.text = "0";
    } else if (source == 'loss' && manualLossCtrl.text.isNotEmpty) {
      manualProfitCtrl.text = "0";
    }

    profit = double.tryParse(manualProfitCtrl.text.replaceAll(',', '')) ?? 0;
    loss = double.tryParse(manualLossCtrl.text.replaceAll(',', '')) ?? 0;
    partnerShare = double.tryParse(partnerShareCtrl.text.replaceAll(',', '')) ?? 0;
    myNetShare = double.tryParse(myShareCtrl.text.replaceAll(',', '')) ?? 0;

    charges = 0;
    setState(() {});
  }

  /* ================= BULK DELETE LOGIC ================= */

  Future<void> _deleteSelectedTrades() async {
    if (_selectedDayKeys.isEmpty) return;
    final confirmed = await _showConfirmDialog(
      title: "Delete Selected?",
      content: "Permanently delete ${_selectedDayKeys.length} entries?",
      confirmColor: Colors.red,
    );
    if (!confirmed) return;

    try {
      Map<String, List<String>> byMonth = {};
      for (var key in _selectedDayKeys) {
        String month = monthFormatter.format(DateTime.parse(key));
        byMonth.putIfAbsent(month, () => []).add(key);
      }

      for (var month in byMonth.keys) {
        final fileName = 'trades_$month.json';
        final files = await saf.list(widget.folderUri);
        if (files.any((f) => f.name == fileName)) {
          final file = files.firstWhere((f) => f.name == fileName);
          final bytes = await safStream.readFileBytes(file.uri);
          List<Map<String, dynamic>> trades = List<Map<String, dynamic>>.from(jsonDecode(utf8.decode(bytes)));
          trades.removeWhere((t) => byMonth[month]!.contains(t['day']));
          await safStream.writeFileBytes(widget.folderUri, fileName, 'application/json', Uint8List.fromList(utf8.encode(jsonEncode(trades))), overwrite: true);
        }
      }
      setState(() => _selectedDayKeys.clear());
      _loadAllTrades();
      Fluttertoast.showToast(msg: "Entries deleted");
    } catch (e) {
      Fluttertoast.showToast(msg: "Bulk delete failed");
    }
  }

  Future<void> _saveTrade() async {
    if (morningCapCtrl.text.isEmpty) {
      Fluttertoast.showToast(msg: "Please fill Morning Capital");
      return;
    }

    final dayKey = DateFormat('yyyy-MM-dd').format(selectedDate);
    final bool isUpdate = allTrades.any((t) => t['day'] == dayKey);

    if (isUpdate) {
      final confirmed = await _showConfirmDialog(
        title: "Update Entry?",
        content: "Data already exists for ${dateFormatter.format(selectedDate)}. Overwrite it?",
        confirmColor: Colors.orange,
      );
      if (!confirmed) return;
    }

    try {
      final fileName = 'trades_${monthFormatter.format(selectedDate)}.json';
      List<Map<String, dynamic>> monthlyTrades = [];

      try {
        final List files = await saf.list(widget.folderUri);
        bool fileExists = files.any((f) => f.name == fileName);
        if (fileExists) {
          final file = files.firstWhere((f) => f.name == fileName);
          final bytes = await safStream.readFileBytes(file.uri);
          monthlyTrades = List<Map<String, dynamic>>.from(jsonDecode(utf8.decode(bytes)));
        }
      } catch (_) {}

      monthlyTrades.removeWhere((t) => t['day'] == dayKey);
      monthlyTrades.add({
        "date": selectedDate.toIso8601String(),
        "day": dayKey,
        "script": scriptCtrl.text.trim(), // Save Script
        "status": selectedStatus ?? "", // Save Status
        "morning_capital": double.tryParse(morningCapCtrl.text.replaceAll(',', '')) ?? 0,
        "note": noteCtrl.text.trim(),
        "profit": profit,
        "loss": loss,
        "charges": charges,
        "share_given": partnerShare,
        "my_share": myNetShare,
      });

      await safStream.writeFileBytes(widget.folderUri, fileName, 'application/json', Uint8List.fromList(utf8.encode(jsonEncode(monthlyTrades))), overwrite: true);

      Fluttertoast.showToast(msg: "Saved Successfully");
      _loadAllTrades();
      _hideKeyboard();
    } catch (e) {
      Fluttertoast.showToast(msg: "Save failed.");
    }
  }

  void _loadAllTrades() async {
    allTrades.clear();
    try {
      final List files = await saf.list(widget.folderUri);
      for (final f in files) {
        if ((f.name ?? '').startsWith('trades_')) {
          final bytes = await safStream.readFileBytes(f.uri);
          allTrades.addAll(List<Map<String, dynamic>>.from(jsonDecode(utf8.decode(bytes))));
        }
      }
      allTrades.sort((a, b) => DateTime.parse(b['date']).compareTo(DateTime.parse(a['date'])));
      if (mounted) {
        _prepareYearAndMonthLists();
        setState(() => _checkAndLoadEntryForDate());
      }
    } catch (_) {}
  }

  void _checkAndLoadEntryForDate() {
    final dayKey = DateFormat('yyyy-MM-dd').format(selectedDate);
    final t = allTrades.firstWhere((e) => e['day'] == dayKey, orElse: () => {});
    if (t.isNotEmpty) {
      morningCapCtrl.text = numFormat.format(t['morning_capital'] ?? 0);
      noteCtrl.text = t['note'] ?? "";
      scriptCtrl.text = t['script'] ?? ""; // Load Script
      selectedStatus = (t['status'] != null && statusOptions.contains(t['status'])) ? t['status'] : null; // Load Status
      manualProfitCtrl.text = numFormat.format(t['profit'] ?? 0);
      manualLossCtrl.text = numFormat.format(t['loss'] ?? 0);
      myShareCtrl.text = numFormat.format(t['my_share'] ?? 0);
      partnerShareCtrl.text = numFormat.format(t['share_given'] ?? 0);
      _calculate();
    } else {
      _resetAll();
    }
  }

  Future<void> _changeFolder() async {
    final pickedDir = await SafUtil().pickDirectory(persistablePermission: true);
    if (pickedDir != null) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('saved_folder_uri', pickedDir.uri);
      if (mounted) {
        Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => TradingTrackerPage(folderUri: pickedDir.uri)));
      }
    }
  }

  /* ================= DATE DROPDOWN SELECTION ================= */

  void _showDateDropdownPicker() {
    DateTime tempDate = selectedDate;

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (BuildContext builder) {
        return SizedBox(
          height: 300,
          child: Column(
            children: [
              // TOOLBAR
              Container(
                decoration: BoxDecoration(
                  color: Colors.grey.shade100,
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TextButton(
                      child: const Text('Cancel', style: TextStyle(color: Colors.red)),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    const Text("Select Date", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                    TextButton(
                      child: const Text('Done', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.blue)),
                      onPressed: () {
                        setState(() {
                          selectedDate = tempDate;
                        });
                        _checkAndLoadEntryForDate();
                        Navigator.of(context).pop();
                      },
                    ),
                  ],
                ),
              ),

              // PICKER
              Expanded(
                child: CupertinoDatePicker(
                  mode: CupertinoDatePickerMode.date,
                  initialDateTime: selectedDate,
                  minimumDate: DateTime(2020),
                  maximumDate: DateTime(2035),
                  onDateTimeChanged: (val) {
                    tempDate = val;
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /* ================= MONTHLY REPORT UTILS ================= */

  Future<void> _exportToPdf(String month, List<Map<String, dynamic>> data, double totalMy) async {
    try {
      final pdf = pw.Document();
      pdf.addPage(pw.Page(
          pageFormat: PdfPageFormat.a4,
          build: (pw.Context context) {
            return pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Text("Trading Report: $month", style: pw.TextStyle(fontSize: 22, fontWeight: pw.FontWeight.bold)),
              pw.SizedBox(height: 20),
              pw.Table.fromTextArray(
                headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10),
                cellStyle: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold), // Reduced font size
                headers: ['Date', 'Script', 'Status', 'Capital', 'Note', 'Partner', 'My Share', 'P/L'], // Added headers
                data: List<List<dynamic>>.generate(data.length, (index) {
                  final t = data[index];
                  return [
                    DateFormat('dd MMM yyyy (E)').format(DateTime.parse(t['date'])),
                    t['script'] ?? '', // NEW
                    t['status'] ?? '', // NEW
                    numFormat.format(t['morning_capital'] ?? 0),
                    t['note'] ?? '',
                    numFormat.format(t['share_given'] ?? 0),
                    numFormat.format(t['my_share'] ?? 0),
                    numFormat.format((t['profit'] ?? 0) - (t['loss'] ?? 0))
                  ];
                }),
              ),
              pw.SizedBox(height: 20),
              pw.Divider(),
              pw.Align(alignment: pw.Alignment.centerRight, child: pw.Text("Grand Total My Share: ${numFormat.format(totalMy)}", style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold))),
            ]);
          }));
      await Printing.layoutPdf(onLayout: (PdfPageFormat format) async => pdf.save());
    } catch (e) { Fluttertoast.showToast(msg: "Error generating PDF"); }
  }

  void _copyToClipboard(String month, List<Map<String, dynamic>> data, double totalMy) {
    String text = "📊 Trading Report: $month\n==============================\n";
    for (var i = 0; i < data.length; i++) {
      final t = data[i];
      text += "${i+1}. 📅 ${DateFormat('dd MMM yyyy (EEEE)').format(DateTime.parse(t['date']))}\n   Script: ${t['script'] ?? ''} | Status: ${t['status'] ?? ''}\nCap: ${numFormat.format(t['morning_capital'] ?? 0)}\n   Note: ${t['note'] ?? ''}\n   My Share: ${numFormat.format(t['my_share'] ?? 0)}\n------------------------------\n";
    }
    text += "\n✅ GRAND TOTAL MY SHARE: ${numFormat.format(totalMy)}";
    Clipboard.setData(ClipboardData(text: text));
    Fluttertoast.showToast(msg: "Report copied to clipboard");
  }

  void _shareReport(String month, double totalMy) async {
    try { await Share.share("📊 Trading Report for $month\n💰 Grand Total My Share: ${numFormat.format(totalMy)}"); } catch (e) { Fluttertoast.showToast(msg: "Share failed."); }
  }

  void _showMonthReport() {
    final currentMonth = selectedReportMonth;
    final monthlyData = allTrades.where((t) {
      final date = DateTime.parse(t['date']);
      if (date.year.toString() != selectedReportYear) return false;
      if (selectedReportMonth == "All") return true;
      return monthFormatter.format(date) == selectedReportMonth;
    }).toList();

    monthlyData.sort((a, b) => DateTime.parse(b['date']).compareTo(DateTime.parse(a['date'])));

    double totalP = 0, totalL = 0, totalPS = 0, totalMy = 0;
    // NEW: Counters
    int t1 = 0, t2 = 0, t3 = 0, sl = 0, slNa = 0, ctc = 0;

    for (var t in monthlyData) {
      final double profit = (t['profit'] ?? 0).toDouble();
      final double loss = (t['loss'] ?? 0).toDouble();
      final double partner = (t['share_given'] ?? 0).toDouble();
      totalP += profit;
      totalL += loss;
      totalPS += partner;
      totalMy += profit - loss - partner;

      // NEW: Count Status
      String status = t['status'] ?? "";
      if (status == "Target 1") t1++;
      else if (status == "Target 2") t2++;
      else if (status == "Target 3") t3++;
      else if (status == "SL Hit") sl++;
      else if (status == "SL Not Active") slNa++;
      else if (status == "Cost to Cost") ctc++;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (context) => Scaffold(
          backgroundColor: const Color(0xFFF5F7FA), // Light cool grey background
          appBar: AppBar(
            backgroundColor: Colors.white,
            foregroundColor: Colors.blueGrey.shade900,
            elevation: 0,
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  selectedReportMonth == "All" ? "Annual Report $selectedReportYear" : "$selectedReportMonth Report",
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 20),
                ),
                Text(
                  "${monthlyData.length} entries",
                  style: TextStyle(fontSize: 12, color: Colors.blueGrey.shade400, fontWeight: FontWeight.normal),
                ),
              ],
            ),
            actions: [
              IconButton(icon: const Icon(Icons.copy_rounded), tooltip: "Copy Text", onPressed: () => _copyToClipboard(currentMonth, monthlyData, totalMy)),
              IconButton(icon: const Icon(Icons.share_rounded), tooltip: "Share", onPressed: () => _shareReport(currentMonth, totalMy)),
              IconButton(icon: const Icon(Icons.picture_as_pdf_rounded, color: Colors.deepOrange), tooltip: "Export PDF", onPressed: () => _exportToPdf(currentMonth, monthlyData, totalMy)),
            ],
          ),
          body: Column(
            children: [
              // 🔽 SUMMARY DASHBOARD
              Container(
                margin: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: totalMy >= 0
                        ? [const Color(0xFF1B5E20), const Color(0xFF2E7D32)]
                        : [const Color(0xFFB71C1C), const Color(0xFFD32F2F)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [
                    BoxShadow(color: (totalMy >= 0 ? Colors.green : Colors.red).withOpacity(0.3), blurRadius: 10, offset: const Offset(0, 5)),
                  ],
                ),
                child: Column(
                  children: [
                    const Text("NET PROFIT / LOSS", style: TextStyle(color: Colors.white70, fontSize: 12, letterSpacing: 1.2, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 4),
                    Text(
                      numFormat.format(totalMy),
                      style: const TextStyle(color: Colors.white, fontSize: 32, fontWeight: FontWeight.w900),
                    ),
                    const SizedBox(height: 16),
                      children: [
                        _summaryMiniItem("Gross Profit", totalP - totalL, Colors.white),
                        Container(width: 1, height: 30, color: Colors.white24),
                        _summaryMiniItem("Partner Share", totalPS, Colors.white),
                        Container(width: 1, height: 30, color: Colors.white24),
                        // NEW: Show Total Count
                        Column(
                          children: [
                            Text("Total Trades", style: TextStyle(color: Colors.white.withOpacity(0.8), fontSize: 11)),
                            const SizedBox(height: 2),
                            Text("${monthlyData.length}", style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
                          ],
                        )
                      ],
                    ),
                    const SizedBox(height: 16),
                    // NEW: Status Counters Row
                    Wrap(
                      spacing: 8, runSpacing: 8,
                      alignment: WrapAlignment.center,
                      children: [
                        _statusChip("T1: $t1", Colors.green.shade100, Colors.green.shade800),
                        _statusChip("T2: $t2", Colors.green.shade100, Colors.green.shade800),
                        _statusChip("T3: $t3", Colors.green.shade100, Colors.green.shade800),
                        _statusChip("SL: $sl", Colors.red.shade100, Colors.red.shade800),
                        _statusChip("SL NA: $slNa", Colors.orange.shade100, Colors.orange.shade800),
                        _statusChip("CTC: $ctc", Colors.blue.shade100, Colors.blue.shade800),
                      ],
                    )
                  ],
                ),
              ),

              // 🔽 FILTERS
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                  children: [
                    Expanded(child: _buildDropdown(selectedReportYear, availableYears, (val) {
                      setState(() {
                        selectedReportYear = val!;
                        selectedReportMonth = "All";
                        _prepareYearAndMonthLists();
                      });
                      Navigator.pop(context);
                      _showMonthReport();
                    })),
                    const SizedBox(width: 12),
                    Expanded(child: _buildDropdown(selectedReportMonth, availableMonths, (val) {
                      setState(() => selectedReportMonth = val!);
                      Navigator.pop(context);
                      _showMonthReport();
                    })),
                  ],
                ),
              ),

              // 🔽 TRANSACTION LIST
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                  itemCount: monthlyData.length,
                  itemBuilder: (context, index) {
                    final t = monthlyData[index];
                    final date = DateTime.parse(t['date']);
                    final double p = (t['profit'] ?? 0).toDouble();
                    final double l = (t['loss'] ?? 0).toDouble();
                    final double ps = (t['share_given'] ?? 0).toDouble();
                    final double my = (t['my_share'] ?? 0).toDouble(); 
                    final double netPL = p - l;
                    final bool isProfit = netPL >= 0;

                    return Card(
                      margin: const EdgeInsets.only(bottom: 12),
                      elevation: 0,
                      color: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: BorderSide(color: Colors.grey.shade100, width: 1),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                      decoration: BoxDecoration(
                                        color: Colors.blueGrey.shade50,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Column(
                                        children: [
                                          Text(DateFormat('dd').format(date), style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: Colors.blueGrey.shade800)),
                                          Text(DateFormat('MMM').format(date).toUpperCase(), style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.blueGrey.shade600)),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(DateFormat('EEEE').format(date), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                                        const SizedBox(height: 2),
                                        // NEW: Show Script
                                        if (t['script'] != null && t['script'].toString().isNotEmpty)
                                           Text(t['script'], style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.blueGrey.shade800)),
                                        // NEW: Show Status
                                        if (t['status'] != null && t['status'].toString().isNotEmpty)
                                            Container(
                                              margin: const EdgeInsets.only(top: 2),
                                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                              decoration: BoxDecoration(color: Colors.grey.shade200, borderRadius: BorderRadius.circular(4)),
                                              child: Text(t['status'], style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.blueGrey.shade700)),
                                            ),

                                        const SizedBox(height: 2),
                                        Text("Cap: ${numFormat.format(t['morning_capital'] ?? 0)}", style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
                                      ],
                                    ),
                                  ],
                                ),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      "${isProfit ? '+' : ''}${numFormat.format(netPL)}",
                                      style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: isProfit ? Colors.green.shade700 : Colors.red.shade700),
                                    ),
                                    if (ps > 0)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 2),
                                        child: Text("Partner: ${numFormat.format(ps)}", style: TextStyle(fontSize: 11, color: Colors.grey.shade500)),
                                      ),
                                  ],
                                )
                              ],
                            ),
                            if ((t['note'] ?? '').isNotEmpty) ...[
                              Padding(
                                padding: const EdgeInsets.only(top: 12, bottom: 8),
                                child: Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: Colors.grey.shade50,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    t['note'],
                                    style: TextStyle(fontStyle: FontStyle.italic, fontSize: 13, color: Colors.blueGrey.shade700),
                                  ),
                                ),
                              ),
                            ],
                            const SizedBox(height: 12),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text("MY SHARE", style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.grey.shade400, letterSpacing: 1)),
                                Text(
                                  numFormat.format(my),
                                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: my >= 0 ? Colors.green.shade800 : Colors.red.shade800),
                                ),
                              ],
                            )
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _summaryMiniItem(String label, double value, Color color) {
    return Column(
      children: [
        Text(label, style: TextStyle(color: color.withOpacity(0.8), fontSize: 11)),
        const SizedBox(height: 2),
        Text(numFormat.format(value), style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 16)),
      ],
    );
  }

  // NEW: Helper for Status Chips
  Widget _statusChip(String label, Color bg, Color text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)),
      child: Text(label, style: TextStyle(color: text, fontWeight: FontWeight.bold, fontSize: 11)),
    );
  }

  Widget _buildDropdown(String value, List<String> items, ValueChanged<String?> onChanged) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 5, offset: const Offset(0, 2))],
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          isExpanded: true,
          icon: Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: Colors.blueGrey.shade400),
          value: value,
          style: TextStyle(color: Colors.blueGrey.shade800, fontWeight: FontWeight.bold, fontSize: 14),
          dropdownColor: Colors.white,
          borderRadius: BorderRadius.circular(16),
          items: items.map((i) => DropdownMenuItem(value: i, child: Text(i))).toList(),
          onChanged: onChanged,
        ),
      ),
    );
  }

  /* ================= UI BUILD ================= */

  @override
  Widget build(BuildContext context) {
    final bool isProfitDay = profit >= loss;
    final Color primaryTheme = isProfitDay ? Colors.green : Colors.red;
    String formattedDate = "${_getDayWithSuffix(DateTime.now().day)} ${DateFormat('MMM yyyy').format(DateTime.now())}";

    final filteredHistory = allTrades.where((t) =>
    monthFormatter.format(DateTime.parse(t['date'])) == monthFormatter.format(selectedDate)
    ).toList();

    final bool isSelectionMode = _selectedDayKeys.isNotEmpty;
    bool isAllSelected = filteredHistory.isNotEmpty && filteredHistory.every((t) => _selectedDayKeys.contains(t['day']));

    return Scaffold(
      resizeToAvoidBottomInset: true, // ✅ ADD THIS
      backgroundColor: Colors.grey.shade50,
      appBar: AppBar(
        toolbarHeight: 75, // Slightly taller for the three-line title
        elevation: 2,
        shadowColor: Colors.black26,
        backgroundColor: isSelectionMode ? Colors.red.shade900 : Colors.blueGrey.shade900,
        foregroundColor: Colors.white,
        leading: isSelectionMode
            ? IconButton(
            icon: const Icon(Icons.close, color: Colors.white),
            onPressed: () => setState(() => _selectedDayKeys.clear())
        )
            : null,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isSelectionMode ? "${_selectedDayKeys.length} Selected" : "Trading Tracker",
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: isSelectionMode ? 20 : 18,
                color: isSelectionMode ? Colors.white : Colors.white,
              ),
            ),
            if (!isSelectionMode) ...[
              const SizedBox(height: 2),
              // Date and Day Row
              Row(
                children: [
                  Text(
                    DateFormat('dd MMM yyyy').format(DateTime.now()),
                    style: const TextStyle(fontSize: 17, color: Colors.white),
                  ),
                  Container(
                    margin: const EdgeInsets.symmetric(horizontal: 6),
                    width: 1,
                    height: 10,
                    color: Colors.white24,
                  ),
                  Text(
                    DateFormat('EEEE').format(DateTime.now()),
                    style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: Colors.white
                    ),
                  ),
                ],
              ),
              // Live Clock
              Text(
                _currentTime,
                style: TextStyle(
                    fontSize: 15,
                    fontFamily: 'monospace',
                    color: Colors.blueGrey.shade100,
                    letterSpacing: 0.5,
                    fontWeight: FontWeight.bold
                ),
              ),
            ],
          ],
        ),
        actions: isSelectionMode
            ? [
          IconButton(
            icon: const Icon(Icons.delete_sweep, color: Colors.white),
            onPressed: _deleteSelectedTrades, // Link to your bulk delete function
            tooltip: 'Delete Selected',
          ),
        ]
            : [
          _buildActionIcon('assets/calendar.png', Icons.calendar_month, _showDateDropdownPicker),
          _buildActionIcon('assets/tradeReport.png', Icons.analytics_outlined, _showMonthReport),
          _buildActionIcon('assets/reset.png', Icons.refresh, _resetAll),
          _buildActionIcon('assets/open-folder.png', Icons.folder_open, _changeFolder),
        ],
      ),
      floatingActionButton: null,
      body: Column(
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Column(
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    color: Colors.blue.shade100,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.blueGrey.shade300),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.event, size: 18),
                      const SizedBox(width: 8),
                      Text(
                        "${DateFormat('dd MMM yyyy (EEEE)').format(selectedDate)} • "
                            "${DateFormat('hh:mm a').format(selectedDate)}",
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),

                Row(children: [
                  Expanded(flex: 3, child: _buildField(morningCapCtrl, "Capital", Icons.account_balance_wallet_outlined, TextInputAction.next, isNumeric: true)),
                  const SizedBox(width: 10),
                  Expanded(flex: 3, child: _buildField(scriptCtrl, "Script", Icons.candlestick_chart, TextInputAction.next, isNumeric: false)),
                ]),
                const SizedBox(height: 10),
                Row(children: [
                   Expanded(flex: 2, child: _buildStatusDropdown()), // Status Dropdown
                   const SizedBox(width: 10),
                   Expanded(flex: 3, child: _buildField(noteCtrl, "Note", Icons.edit_note, TextInputAction.next, isNumeric: false)),
                ]),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(child: _buildField(manualProfitCtrl, "Profit", Icons.trending_up, TextInputAction.next, color: Colors.green.shade50, source: 'profit', isNumeric: true)),
                  const SizedBox(width: 10),
                  Expanded(child: _buildField(manualLossCtrl, "Loss", Icons.trending_down, TextInputAction.next, color: Colors.red.shade50, source: 'loss', isNumeric: true)),
                ]),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(child: _buildField(myShareCtrl, "My Share", Icons.person_outline, TextInputAction.next, color: Colors.indigo.shade50, isNumeric: true)),
                  const SizedBox(width: 10),
                  Expanded(child: _buildField(partnerShareCtrl, "Partner Share", Icons.people_outline, TextInputAction.done, onDone: _saveTrade, color: Colors.blueGrey.shade50, isNumeric: true)),
                ]),
                const SizedBox(height: 12),
                SizedBox(width: double.infinity, height: 45, child: ElevatedButton(style: ElevatedButton.styleFrom(backgroundColor: Colors.blueGrey.shade900, foregroundColor: Colors.white), onPressed: _saveTrade, child: const Text("SAVE ENTRY", style: TextStyle(fontWeight: FontWeight.bold)))),
                const SizedBox(height: 15),
                Row(children: [
                  const Icon(Icons.history, size: 16),
                  const SizedBox(width: 8),
                  Text("SAVED HISTORY (${monthFormatter.format(selectedDate)})", style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 11)),
                  const Spacer(),
                  if (isSelectionMode) ...[
                    const Text("Select All", style: TextStyle(fontSize: 11, color: Colors.grey)),
                    Checkbox(
                      visualDensity: VisualDensity.compact,
                      value: isAllSelected,
                      onChanged: (val) {
                        setState(() {
                          if (val == true) {
                            for (var t in filteredHistory) _selectedDayKeys.add(t['day']);
                          } else {
                            _selectedDayKeys.clear();
                          }
                        });
                      },
                    ),
                  ]
                ]),
                const Divider(height: 10),
              ],
            ),
          ),

          Expanded(
            child: Scrollbar(
              controller: _historyScrollController,
              thumbVisibility: true,
              thickness: 6,
              radius: const Radius.circular(10),
              child: ListView.builder(
                controller: _historyScrollController,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                physics: const AlwaysScrollableScrollPhysics(),
                itemCount: filteredHistory.length,
                itemBuilder: (context, index) {
                  final t = filteredHistory[index];
                  final bool isSelected = _selectedDayKeys.contains(t['day']);
                  final bool isPositive = (t['profit'] ?? 0) >= (t['loss'] ?? 0);
                  final bool isActiveDate =
                      DateFormat('yyyy-MM-dd').format(DateTime.parse(t['date'])) ==
                          DateFormat('yyyy-MM-dd').format(selectedDate);
                  final String displayDate = DateFormat('dd MMM yyyy , EEEE').format(DateTime.parse(t['date']));

                  return Card(
                      elevation: 0,
                      color: isActiveDate
                          ? Colors.blue.shade50
                          : isSelected
                          ? Colors.red.shade50
                          : Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(
                          color: isActiveDate
                              ? Colors.blue.shade400
                              : isSelected
                              ? Colors.red.shade300
                              : Colors.grey.shade200,
                          width: isActiveDate ? 1.5 : 1,
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: ListTile(
                          dense: false,
                          leading: isSelectionMode
                              ? Checkbox(
                              value: isSelected,
                              onChanged: (val) {
                                setState(() => val == true ? _selectedDayKeys.add(t['day']) : _selectedDayKeys.remove(t['day']));
                              }
                          )
                              : CircleAvatar(
                            backgroundColor: isPositive ? Colors.green.shade50 : Colors.red.shade50,
                            child: Icon(
                                isPositive ? Icons.trending_up : Icons.trending_down,
                                color: isPositive ? Colors.green : Colors.red
                            ),
                          ),
                          title: Text(
                              displayDate,
                              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14)
                          ),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                "Cap: ${numFormat.format(t['morning_capital'] ?? 0)}",
                                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.grey),
                              ),
                              if (t['note'] != null && t['note'].toString().isNotEmpty)
                                Text("note: ""${t['note']}", style: const TextStyle(fontSize: 13, fontStyle: FontStyle.italic, color: Colors.blueGrey)),
                            ],
                          ),
                          trailing: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                isPositive ? "+${numFormat.format(t['profit'] ?? 0)}" : "-${numFormat.format(t['loss'] ?? 0)}",
                                style: TextStyle(
                                    color: isPositive ? Colors.green.shade700 : Colors.red.shade700,
                                    fontWeight: FontWeight.w900,
                                    fontSize: 16
                                ),
                              ),
                              const Text("Net P/L", style: TextStyle(fontSize: 12, color: Colors.grey)),
                            ],
                          ),
                          onTap: () {
                            if (isSelectionMode) {
                              setState(() => isSelected ? _selectedDayKeys.remove(t['day']) : _selectedDayKeys.add(t['day']));
                            } else {
                              setState(() => selectedDate = DateTime.parse(t['date']));
                              _checkAndLoadEntryForDate();
                            }
                          },
                          onLongPress: () {
                            if (!isSelectionMode) {
                              setState(() => _selectedDayKeys.add(t['day']));
                            }
                          },
                        ),
                      )
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  /* ================= BUILD HELPERS ================= */

  Widget _summaryItem(String label, String value) => Column(children: [
    Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12)),
    Text(value, style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
  ]);

  Widget _buildField(TextEditingController ctrl, String label, IconData icon, TextInputAction action, {Color? color, String? source, required bool isNumeric, VoidCallback? onDone}) {
    return Container(
      decoration: BoxDecoration(color: color ?? Colors.white, borderRadius: BorderRadius.circular(10), border: Border.all(color: Colors.grey.shade300)),
      child: TextField(
        controller: ctrl,
        keyboardType: isNumeric ? TextInputType.number : TextInputType.text,
        textInputAction: action,
        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
        decoration: InputDecoration(
          prefixIcon: Icon(icon, size: 20),
          labelText: label,
          labelStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.normal),
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        ),
        onChanged: (_) => _calculate(source: source),
        onSubmitted: (_) { if (onDone != null) onDone(); },
      ),
    );
  }

  Widget _buildStatusDropdown() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          isExpanded: true,
          hint: const Text("Status", style: TextStyle(fontSize: 12)),
          value: selectedStatus,
          icon: const Icon(Icons.arrow_drop_down, color: Colors.blueGrey),
          items: statusOptions.map((String value) {
            return DropdownMenuItem<String>(
              value: value,
              child: Text(value, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
            );
          }).toList(),
          onChanged: (newValue) {
            setState(() {
              selectedStatus = newValue;
            });
          },
        ),
      ),
    );
  }

  Future<bool> _showConfirmDialog({required String title, required String content, Color? confirmColor}) async {
    return await showDialog(context: context, builder: (context) => AlertDialog(
      title: Text(title), content: Text(content),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text("CANCEL")),
        ElevatedButton(
          style: ElevatedButton.styleFrom(backgroundColor: confirmColor ?? Colors.blueGrey),
          onPressed: () => Navigator.pop(context, true),
          child: const Text("PROCEED", style: TextStyle(color: Colors.white)),
        ),
      ],
    )) ?? false;
  }
}