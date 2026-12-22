import 'dart:convert';
import 'package:csv/csv.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../models/transaction_model.dart';
import '../models/user_profile_model.dart';
import '../models/budget_model.dart';
import '../models/category_model.dart';
import '../services/monthly_report_service.dart';
import '../services/local_storage_service.dart';
import '../utils/formatters.dart';

class ReportService {
  /// Generates a CSV data export with user profile info and triggers local file sharing
  static Future<String> generateCSVReport(
    List<TransactionModel> transactions, {
    String? monthTitle,
    UserProfileModel? userProfile,
    String? currencySymbol,
  }) async {
    final user = userProfile ??
        LocalStorageService.getCurrentUser() ??
        UserProfileModel(
          uid: 'user_guest',
          name: 'Alex',
          email: 'alex@pocketify.app',
        );

    final effectiveCurrency = currencySymbol ?? user.currency;
    final generatedAt = DateTime.now().toIso8601String();

    final List<List<dynamic>> rows = [
      ['# POCKETIFY FINANCIAL STATEMENT EXPORT'],
      ['Account Holder', user.name],
      ['Email Address', user.email],
      ['Account UID', user.uid],
      ['Reporting Period', monthTitle ?? 'All Time'],
      ['Currency', effectiveCurrency],
      ['Generated At', generatedAt],
      ['Total Records', transactions.length],
      [], // Blank line separator
      [
        'Transaction ID',
        'Type',
        'Amount ($effectiveCurrency)',
        'Category',
        'Payment Method',
        'Date',
        'Description / Payee',
        'Notes',
        'Tags',
      ],
    ];

    for (final t in transactions) {
      rows.add([
        t.id,
        t.type.name.toUpperCase(),
        t.amount,
        t.category,
        t.paymentMethod,
        Formatters.formatDate(t.date),
        t.description,
        t.notes ?? '',
        t.tags.join(', '),
      ]);
    }

    final csvData = const ListToCsvConverter().convert(rows);
    final prefix = monthTitle != null
        ? 'Pocketify_Report_${monthTitle.replaceAll(' ', '_')}'
        : 'Pocketify_Report';
    final fileName = '${prefix}_${DateTime.now().millisecondsSinceEpoch}.csv';

    final bytes = Uint8List.fromList(utf8.encode(csvData));
    await Printing.sharePdf(bytes: bytes, filename: fileName);
    return fileName;
  }

  /// Generates an executive-ready, highly attractive PDF Financial Statement
  static Future<void> printPDFReport(
    List<TransactionModel> transactions,
    String currencySymbol, {
    String? monthTitle,
    DateTime? targetMonth,
    UserProfileModel? userProfile,
    MonthlyReportData? reportData,
    List<BudgetModel>? budgets,
    List<CategoryModel>? categories,
  }) async {
    final pdf = pw.Document();

    // User profile resolution
    final user = userProfile ??
        LocalStorageService.getCurrentUser() ??
        UserProfileModel(
          uid: 'user_guest',
          name: 'Alex',
          email: 'alex@pocketify.app',
        );

    // Resolve month
    final effectiveMonth = targetMonth ??
        (transactions.isNotEmpty ? transactions.first.date : DateTime.now());

    // Generate or use existing detailed monthly report data
    final MonthlyReportData report = reportData ??
        MonthlyReportService.generateReport(
          transactions: transactions,
          budgets: budgets ?? LocalStorageService.getBudgets(),
          targetMonth: effectiveMonth,
          categories: categories ?? LocalStorageService.getCategories(),
        );

    // Load Unicode TrueType font (Roboto) for global currency symbols
    pw.Font? fontBase;
    pw.Font? fontBold;
    pw.Font? fontItalic;

    try {
      fontBase = await PdfGoogleFonts.robotoRegular();
      fontBold = await PdfGoogleFonts.robotoBold();
      fontItalic = await PdfGoogleFonts.robotoItalic();
    } catch (_) {
      try {
        fontBase = await PdfGoogleFonts.interRegular();
        fontBold = await PdfGoogleFonts.interBold();
        fontItalic = await PdfGoogleFonts.interItalic();
      } catch (_) {
        // Fallback to standard PDF font if offline
      }
    }

    final themeData = (fontBase != null && fontBold != null)
        ? pw.ThemeData.withFont(
            base: fontBase,
            bold: fontBold,
            italic: fontItalic ?? fontBase,
          )
        : pw.ThemeData.base();

    // Load official Pocketify Logo
    pw.MemoryImage? logoImage;
    try {
      final logoData = await rootBundle.load('assets/images/app_icon.png');
      logoImage = pw.MemoryImage(logoData.buffer.asUint8List());
    } catch (_) {
      // Graceful fallback for headless/test environment
    }

    final effectiveSymbol = (fontBase == null && currencySymbol == '₹')
        ? 'INR '
        : currencySymbol;

    // Palette tokens - Premium Fintech Aesthetic
    final brandPrimary = PdfColor.fromHex('#4F46E5'); // Deep Indigo
    final brandDark = PdfColor.fromHex('#0F172A'); // Slate 900
    final brandAccent = PdfColor.fromHex('#6366F1'); // Indigo 500
    final colorIncome = PdfColor.fromHex('#059669'); // Emerald 600
    final colorExpense = PdfColor.fromHex('#E11D48'); // Rose 600
    final colorSavings = PdfColor.fromHex('#2563EB'); // Blue 600
    final colorWarning = PdfColor.fromHex('#D97706'); // Amber 600
    final bgLight = PdfColor.fromHex('#F8FAFC'); // Slate 50
    final bgCard = PdfColor.fromHex('#FFFFFF'); // Pure White
    final borderSubtle = PdfColor.fromHex('#E2E8F0'); // Slate 200
    final textMuted = PdfColor.fromHex('#64748B'); // Slate 500
    final textDark = PdfColor.fromHex('#1E293B'); // Slate 800

    final displayPeriod = monthTitle ?? Formatters.formatMonthYear(effectiveMonth);
    final issueDateTime = '${Formatters.formatDate(DateTime.now())} • ${Formatters.formatTime(DateTime.now())}';
    final statementRef = 'PKT-${effectiveMonth.year}${effectiveMonth.month.toString().padLeft(2, '0')}-${user.uid.hashCode.abs().toString().padLeft(6, '0').substring(0, 6)}';

    // Sorting transactions by date descending for ledger
    final sortedTxs = List<TransactionModel>.from(transactions)
      ..sort((a, b) => b.date.compareTo(a.date));

    // Sort top expense categories
    final sortedCategories = report.categoryExpenses.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final top5Categories = sortedCategories.take(5).toList();

    // Sort top payment methods
    final sortedPaymentMethods = report.paymentMethodExpenses.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    // Category Budgets list
    final categoryBudgets = report.categoryBudgetLimits.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    pdf.addPage(
      pw.MultiPage(
        theme: themeData,
        pageFormat: PdfPageFormat.a4.copyWith(
          marginTop: 20,
          marginBottom: 20,
          marginLeft: 22,
          marginRight: 22,
        ),
        footer: (pw.Context context) {
          return pw.Column(
            children: [
              pw.Divider(color: borderSubtle, thickness: 0.8),
              pw.SizedBox(height: 5),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Row(
                    children: [
                      pw.Container(
                        width: 6,
                        height: 6,
                        decoration: pw.BoxDecoration(
                          color: colorIncome,
                          shape: pw.BoxShape.circle,
                        ),
                      ),
                      pw.SizedBox(width: 5),
                      pw.Text(
                        'Verified Local Financial Statement • 256-bit Encrypted Local Storage',
                        style: pw.TextStyle(fontSize: 7.5, color: textMuted),
                      ),
                    ],
                  ),
                  pw.Container(
                    padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: pw.BoxDecoration(
                      color: bgLight,
                      borderRadius: pw.BorderRadius.circular(4),
                      border: pw.Border.all(color: borderSubtle, width: 0.6),
                    ),
                    child: pw.Text(
                      'Page ${context.pageNumber} of ${context.pagesCount}',
                      style: pw.TextStyle(
                        fontSize: 7.5,
                        color: textDark,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
        build: (pw.Context context) => [
          // ── TOP BRAND HEADER BANNER (First Page Only) ────────────────────
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: pw.BoxDecoration(
              color: brandDark,
              borderRadius: pw.BorderRadius.circular(12),
              boxShadow: const [
                pw.BoxShadow(
                  color: PdfColors.grey400,
                  blurRadius: 4,
                  offset: PdfPoint(0, 2),
                ),
              ],
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                // Official Logo + Title
                pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.center,
                  children: [
                    pw.Container(
                      width: 38,
                      height: 38,
                      decoration: pw.BoxDecoration(
                        color: brandPrimary,
                        borderRadius: pw.BorderRadius.circular(9),
                      ),
                      child: logoImage != null
                          ? pw.ClipRRect(
                              horizontalRadius: 9,
                              verticalRadius: 9,
                              child: pw.Image(logoImage, fit: pw.BoxFit.cover),
                            )
                          : pw.Center(
                              child: pw.Text(
                                'P',
                                style: pw.TextStyle(
                                  color: PdfColors.white,
                                  fontSize: 22,
                                  fontWeight: pw.FontWeight.bold,
                                ),
                              ),
                            ),
                    ),
                    pw.SizedBox(width: 12),
                    pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Row(
                          children: [
                            pw.Text(
                              'POCKETIFY',
                              style: pw.TextStyle(
                                color: PdfColors.white,
                                fontSize: 16,
                                fontWeight: pw.FontWeight.bold,
                                letterSpacing: 1.5,
                              ),
                            ),
                            pw.SizedBox(width: 8),
                            pw.Container(
                              padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: pw.BoxDecoration(
                                color: brandAccent.shade(0.35),
                                borderRadius: pw.BorderRadius.circular(4),
                                border: pw.Border.all(color: brandAccent, width: 0.5),
                              ),
                              child: pw.Text(
                                'OFFICIAL STATEMENT',
                                style: pw.TextStyle(
                                  color: PdfColor.fromHex('#C7D2FE'),
                                  fontSize: 6.5,
                                  fontWeight: pw.FontWeight.bold,
                                  letterSpacing: 0.5,
                                ),
                              ),
                            ),
                          ],
                        ),
                        pw.SizedBox(height: 2),
                        pw.Text(
                          'Executive Monthly Financial & Intelligence Report',
                          style: pw.TextStyle(
                            color: PdfColor.fromHex('#94A3B8'),
                            fontSize: 8.5,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),

                // Statement Reference & Period
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Container(
                      padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 3.5),
                      decoration: pw.BoxDecoration(
                        color: brandPrimary,
                        borderRadius: pw.BorderRadius.circular(6),
                      ),
                      child: pw.Text(
                        displayPeriod.toUpperCase(),
                        style: pw.TextStyle(
                          color: PdfColors.white,
                          fontSize: 9,
                          fontWeight: pw.FontWeight.bold,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ),
                    pw.SizedBox(height: 3),
                    pw.Text(
                      'Ref: $statementRef',
                      style: pw.TextStyle(
                        color: PdfColor.fromHex('#CBD5E1'),
                        fontSize: 7.5,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 10),

          // ── SECTION 1: User & Statement Metadata Card ─────────────────────
          pw.Container(
            padding: const pw.EdgeInsets.all(12),
            decoration: pw.BoxDecoration(
              color: bgLight,
              borderRadius: pw.BorderRadius.circular(10),
              border: pw.Border.all(color: borderSubtle, width: 0.8),
            ),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                // Left Column: Account Holder
                pw.Expanded(
                  flex: 5,
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Row(
                        children: [
                          pw.Container(
                            width: 3,
                            height: 10,
                            decoration: pw.BoxDecoration(
                              color: brandPrimary,
                              borderRadius: pw.BorderRadius.circular(2),
                            ),
                          ),
                          pw.SizedBox(width: 5),
                          pw.Text(
                            'ACCOUNT HOLDER DETAILS',
                            style: pw.TextStyle(
                              fontSize: 7.5,
                              fontWeight: pw.FontWeight.bold,
                              color: brandPrimary,
                              letterSpacing: 0.5,
                            ),
                          ),
                        ],
                      ),
                      pw.SizedBox(height: 6),
                      _buildMetaRow('Name', user.name, isBold: true),
                      pw.SizedBox(height: 2.5),
                      _buildMetaRow('Email', user.email),
                      pw.SizedBox(height: 2.5),
                      _buildMetaRow('Account UID', user.uid),
                    ],
                  ),
                ),

                pw.Container(width: 1, height: 55, color: borderSubtle),
                pw.SizedBox(width: 14),

                // Right Column: Statement Specs
                pw.Expanded(
                  flex: 5,
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Row(
                        children: [
                          pw.Container(
                            width: 3,
                            height: 10,
                            decoration: pw.BoxDecoration(
                              color: brandAccent,
                              borderRadius: pw.BorderRadius.circular(2),
                            ),
                          ),
                          pw.SizedBox(width: 5),
                          pw.Text(
                            'STATEMENT SPECIFICATIONS',
                            style: pw.TextStyle(
                              fontSize: 7.5,
                              fontWeight: pw.FontWeight.bold,
                              color: brandAccent,
                              letterSpacing: 0.5,
                            ),
                          ),
                        ],
                      ),
                      pw.SizedBox(height: 6),
                      _buildMetaRow('Statement Period', displayPeriod, isBold: true),
                      pw.SizedBox(height: 2.5),
                      _buildMetaRow('Base Currency', '$effectiveSymbol (${user.currency})'),
                      pw.SizedBox(height: 2.5),
                      _buildMetaRow('Issue Timestamp', issueDateTime),
                    ],
                  ),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 10),

          // ── SECTION 2: Executive Overall Financial Matrix ─────────────────
          pw.Row(
            children: [
              _buildHeroKpiCard(
                title: 'TOTAL MONTHLY INCOME',
                subtitle: '${report.incomeCount} credits received',
                value: Formatters.formatCurrency(report.totalIncome, symbol: effectiveSymbol),
                accentColor: colorIncome,
                bgColor: PdfColor.fromHex('#F0FDF4'),
                borderColor: PdfColor.fromHex('#BBF7D0'),
              ),
              pw.SizedBox(width: 6),
              _buildHeroKpiCard(
                title: 'OVERALL MONTHLY EXPENSE',
                subtitle: '${report.expenseCount} total debits',
                value: Formatters.formatCurrency(report.totalExpense, symbol: effectiveSymbol),
                accentColor: colorExpense,
                bgColor: PdfColor.fromHex('#FFF1F2'),
                borderColor: PdfColor.fromHex('#FECDD3'),
              ),
              pw.SizedBox(width: 6),
              _buildHeroKpiCard(
                title: 'NET SAVINGS / CASHFLOW',
                subtitle: report.netSavings >= 0 ? 'Surplus Available' : 'Monthly Deficit',
                value: Formatters.formatCurrency(report.netSavings, symbol: effectiveSymbol),
                accentColor: report.netSavings >= 0 ? colorSavings : colorExpense,
                bgColor: PdfColor.fromHex('#EFF6FF'),
                borderColor: PdfColor.fromHex('#BFDBFE'),
              ),
              pw.SizedBox(width: 6),
              _buildHeroKpiCard(
                title: 'SAVINGS RATE',
                subtitle: 'Target: >= 20%',
                value: '${report.savingsRate.toStringAsFixed(1)}%',
                accentColor: brandPrimary,
                bgColor: PdfColor.fromHex('#EEF2FF'),
                borderColor: PdfColor.fromHex('#C7D2FE'),
              ),
            ],
          ),
          pw.SizedBox(height: 10),

          // ── SECTION 3: Budget Total Allocation & Expense Performance ──────
          pw.Container(
            padding: const pw.EdgeInsets.all(12),
            decoration: pw.BoxDecoration(
              color: bgLight,
              borderRadius: pw.BorderRadius.circular(10),
              border: pw.Border.all(color: borderSubtle, width: 0.8),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Row(
                      children: [
                        pw.Container(
                          width: 3,
                          height: 11,
                          decoration: pw.BoxDecoration(
                            color: brandPrimary,
                            borderRadius: pw.BorderRadius.circular(2),
                          ),
                        ),
                        pw.SizedBox(width: 6),
                        pw.Text(
                          'BUDGET TOTAL ALLOCATION & EXPENSE PERFORMANCE',
                          style: pw.TextStyle(
                            fontSize: 8.5,
                            fontWeight: pw.FontWeight.bold,
                            color: brandDark,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ],
                    ),
                    pw.Container(
                      padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                      decoration: pw.BoxDecoration(
                        color: report.budgetLimit <= 0
                            ? PdfColors.grey300
                            : (report.budgetUtilization > 100
                                ? colorExpense.shade(0.15)
                                : (report.budgetUtilization > 80 ? colorWarning.shade(0.15) : colorIncome.shade(0.15))),
                        borderRadius: pw.BorderRadius.circular(4),
                        border: pw.Border.all(
                          color: report.budgetLimit <= 0
                              ? PdfColors.grey400
                              : (report.budgetUtilization > 100
                                  ? colorExpense
                                  : (report.budgetUtilization > 80 ? colorWarning : colorIncome)),
                          width: 0.5,
                        ),
                      ),
                      child: pw.Text(
                        report.budgetLimit <= 0
                            ? 'No Budget Limit Configured'
                            : (report.budgetUtilization > 100
                                ? 'OVERBUDGET (${report.budgetUtilization.toStringAsFixed(1)}%)'
                                : (report.budgetUtilization > 80
                                    ? 'NEAR LIMIT (${report.budgetUtilization.toStringAsFixed(1)}%)'
                                    : 'ON TRACK (${report.budgetUtilization.toStringAsFixed(1)}% USED)')),
                        style: pw.TextStyle(
                          fontSize: 7.5,
                          fontWeight: pw.FontWeight.bold,
                          color: report.budgetLimit <= 0
                              ? PdfColors.grey800
                              : (report.budgetUtilization > 100
                                  ? colorExpense
                                  : (report.budgetUtilization > 80 ? colorWarning : colorIncome)),
                        ),
                      ),
                    ),
                  ],
                ),
                pw.SizedBox(height: 8),

                // 3 Budget KPI Cards: Allocated | Budgeted Spent | Remaining
                pw.Row(
                  children: [
                    _buildBudgetMetricTile(
                      label: 'TOTAL BUDGET ALLOCATED',
                      value: report.budgetLimit > 0
                          ? Formatters.formatCurrency(report.budgetLimit, symbol: effectiveSymbol)
                          : 'No Cap Configured',
                      textColor: brandDark,
                      bgColor: bgCard,
                    ),
                    pw.SizedBox(width: 6),
                    _buildBudgetMetricTile(
                      label: 'BUDGETED EXPENSES SPENT',
                      value: Formatters.formatCurrency(report.budgetSpent, symbol: effectiveSymbol),
                      textColor: colorExpense,
                      bgColor: bgCard,
                    ),
                    pw.SizedBox(width: 6),
                    _buildBudgetMetricTile(
                      label: report.budgetSpent > report.budgetLimit && report.budgetLimit > 0
                          ? 'EXCEEDED BY'
                          : 'BUDGET REMAINING',
                      value: report.budgetLimit > 0
                          ? Formatters.formatCurrency(
                              (report.budgetLimit - report.budgetSpent).abs(),
                              symbol: effectiveSymbol,
                            )
                          : 'N/A',
                      textColor: (report.budgetSpent > report.budgetLimit && report.budgetLimit > 0)
                          ? colorExpense
                          : colorIncome,
                      bgColor: bgCard,
                    ),
                  ],
                ),
                pw.SizedBox(height: 8),

                // Overall Budget Progress Bar
                if (report.budgetLimit > 0) ...[
                  pw.Stack(
                    children: [
                      pw.Container(
                        height: 6,
                        width: double.infinity,
                        decoration: pw.BoxDecoration(
                          color: borderSubtle,
                          borderRadius: pw.BorderRadius.circular(3),
                        ),
                      ),
                      pw.Container(
                        height: 6,
                        width: (report.budgetUtilization.clamp(0, 100) / 100) * 500,
                        decoration: pw.BoxDecoration(
                          color: report.budgetUtilization > 100
                              ? colorExpense
                              : (report.budgetUtilization > 80 ? colorWarning : colorIncome),
                          borderRadius: pw.BorderRadius.circular(3),
                        ),
                      ),
                    ],
                  ),
                  pw.SizedBox(height: 8),
                ],

                // Category-wise Budget Breakdown Table
                if (categoryBudgets.isNotEmpty) ...[
                  pw.Text(
                    'CATEGORY-WISE BUDGET ALLOCATION VS ACTUAL EXPENSES',
                    style: pw.TextStyle(
                      fontSize: 7.5,
                      fontWeight: pw.FontWeight.bold,
                      color: textMuted,
                      letterSpacing: 0.4,
                    ),
                  ),
                  pw.SizedBox(height: 4),
                  pw.Table(
                    border: pw.TableBorder.all(color: borderSubtle, width: 0.5),
                    columnWidths: const {
                      0: pw.FlexColumnWidth(2.5), // Category
                      1: pw.FlexColumnWidth(2.0), // Allocated
                      2: pw.FlexColumnWidth(2.0), // Actual Spent
                      3: pw.FlexColumnWidth(2.0), // Remaining
                      4: pw.FlexColumnWidth(1.8), // Utilization
                    },
                    children: [
                      pw.TableRow(
                        decoration: pw.BoxDecoration(color: PdfColor.fromHex('#E2E8F0')),
                        children: [
                          _buildTableCell('CATEGORY', isHeader: false, isBold: true),
                          _buildTableCell('BUDGET ALLOCATED', isHeader: false, isBold: true, alignRight: true),
                          _buildTableCell('ACTUAL SPENT', isHeader: false, isBold: true, alignRight: true),
                          _buildTableCell('REMAINING', isHeader: false, isBold: true, alignRight: true),
                          _buildTableCell('UTILIZATION', isHeader: false, isBold: true, alignRight: true),
                        ],
                      ),
                      ...categoryBudgets.map((entry) {
                        final catName = entry.key;
                        final limit = entry.value;
                        final spent = report.categoryBudgetSpent[catName] ?? 0.0;
                        final rem = limit - spent;
                        final util = limit > 0 ? (spent / limit * 100.0) : 0.0;
                        final isOver = spent > limit;

                        return pw.TableRow(
                          decoration: const pw.BoxDecoration(color: PdfColors.white),
                          children: [
                            _buildTableCell(catName, isBold: true),
                            _buildTableCell(Formatters.formatCurrency(limit, symbol: effectiveSymbol), alignRight: true),
                            _buildTableCell(
                              Formatters.formatCurrency(spent, symbol: effectiveSymbol),
                              alignRight: true,
                              textColor: spent > 0 ? colorExpense : textDark,
                            ),
                            _buildTableCell(
                              isOver
                                  ? '-${Formatters.formatCurrency(rem.abs(), symbol: effectiveSymbol)}'
                                  : Formatters.formatCurrency(rem, symbol: effectiveSymbol),
                              alignRight: true,
                              textColor: isOver ? colorExpense : colorIncome,
                              isBold: true,
                            ),
                            _buildTableCell(
                              '${util.toStringAsFixed(0)}%',
                              alignRight: true,
                              textColor: isOver ? colorExpense : (util > 80 ? colorWarning : colorIncome),
                              isBold: true,
                            ),
                          ],
                        );
                      }),
                    ],
                  ),
                ],
              ],
            ),
          ),
          pw.SizedBox(height: 10),

          // ── SECTION 4: Top Spending Categories & Payment Channels ───────
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              // Top 5 Categories Breakdown
              pw.Expanded(
                flex: 6,
                child: pw.Container(
                  padding: const pw.EdgeInsets.all(12),
                  decoration: pw.BoxDecoration(
                    color: bgLight,
                    borderRadius: pw.BorderRadius.circular(10),
                    border: pw.Border.all(color: borderSubtle, width: 0.8),
                  ),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Row(
                        children: [
                          pw.Container(
                            width: 3,
                            height: 10,
                            decoration: pw.BoxDecoration(
                              color: brandPrimary,
                              borderRadius: pw.BorderRadius.circular(2),
                            ),
                          ),
                          pw.SizedBox(width: 5),
                          pw.Text(
                            'TOP OVERALL EXPENSE CATEGORIES',
                            style: pw.TextStyle(
                              fontSize: 8,
                              fontWeight: pw.FontWeight.bold,
                              color: textDark,
                              letterSpacing: 0.5,
                            ),
                          ),
                        ],
                      ),
                      pw.SizedBox(height: 8),
                      if (top5Categories.isEmpty)
                        pw.Text('No expense categories recorded', style: pw.TextStyle(fontSize: 8, color: textMuted))
                      else
                        ...top5Categories.asMap().entries.map((entry) {
                          final rank = entry.key + 1;
                          final cat = entry.value;
                          final catPct = report.totalExpense > 0 ? (cat.value / report.totalExpense * 100.0) : 0.0;

                          return pw.Padding(
                            padding: const pw.EdgeInsets.symmetric(vertical: 3),
                            child: pw.Column(
                              children: [
                                pw.Row(
                                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                                  children: [
                                    pw.Row(
                                      children: [
                                        pw.Container(
                                          width: 14,
                                          height: 14,
                                          decoration: pw.BoxDecoration(
                                            color: brandPrimary.shade(0.12),
                                            shape: pw.BoxShape.circle,
                                          ),
                                          child: pw.Center(
                                            child: pw.Text(
                                              '$rank',
                                              style: pw.TextStyle(
                                                fontSize: 7,
                                                fontWeight: pw.FontWeight.bold,
                                                color: brandPrimary,
                                              ),
                                            ),
                                          ),
                                        ),
                                        pw.SizedBox(width: 6),
                                        pw.Text(
                                          cat.key,
                                          style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: textDark),
                                        ),
                                      ],
                                    ),
                                    pw.Text(
                                      '${Formatters.formatCurrency(cat.value, symbol: effectiveSymbol)} (${catPct.toStringAsFixed(1)}%)',
                                      style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: textDark),
                                    ),
                                  ],
                                ),
                                pw.SizedBox(height: 2.5),
                                pw.Stack(
                                  children: [
                                    pw.Container(
                                      height: 5,
                                      width: double.infinity,
                                      decoration: pw.BoxDecoration(
                                        color: borderSubtle,
                                        borderRadius: pw.BorderRadius.circular(2.5),
                                      ),
                                    ),
                                    pw.Container(
                                      height: 5,
                                      width: (catPct.clamp(0, 100) / 100) * 220,
                                      decoration: pw.BoxDecoration(
                                        color: rank == 1 ? brandPrimary : brandAccent,
                                        borderRadius: pw.BorderRadius.circular(2.5),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          );
                        }),
                    ],
                  ),
                ),
              ),
              pw.SizedBox(width: 8),

              // Payment Methods & Channel Distribution
              pw.Expanded(
                flex: 4,
                child: pw.Container(
                  padding: const pw.EdgeInsets.all(12),
                  decoration: pw.BoxDecoration(
                    color: bgLight,
                    borderRadius: pw.BorderRadius.circular(10),
                    border: pw.Border.all(color: borderSubtle, width: 0.8),
                  ),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Row(
                        children: [
                          pw.Container(
                            width: 3,
                            height: 10,
                            decoration: pw.BoxDecoration(
                              color: brandAccent,
                              borderRadius: pw.BorderRadius.circular(2),
                            ),
                          ),
                          pw.SizedBox(width: 5),
                          pw.Text(
                            'PAYMENT CHANNELS',
                            style: pw.TextStyle(
                              fontSize: 8,
                              fontWeight: pw.FontWeight.bold,
                              color: textDark,
                              letterSpacing: 0.5,
                            ),
                          ),
                        ],
                      ),
                      pw.SizedBox(height: 8),
                      pw.Row(
                        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                        children: [
                          pw.Text('Digital Outflow:', style: pw.TextStyle(fontSize: 7.5, color: textMuted)),
                          pw.Container(
                            padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                            decoration: pw.BoxDecoration(
                              color: brandPrimary.shade(0.12),
                              borderRadius: pw.BorderRadius.circular(4),
                            ),
                            child: pw.Text(
                              '${report.digitalSpendPct.toStringAsFixed(1)}%',
                              style: pw.TextStyle(fontSize: 7.5, fontWeight: pw.FontWeight.bold, color: brandPrimary),
                            ),
                          ),
                        ],
                      ),
                      pw.SizedBox(height: 3),
                      pw.Row(
                        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                        children: [
                          pw.Text('Cash Outflow:', style: pw.TextStyle(fontSize: 7.5, color: textMuted)),
                          pw.Container(
                            padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                            decoration: pw.BoxDecoration(
                              color: colorWarning.shade(0.15),
                              borderRadius: pw.BorderRadius.circular(4),
                            ),
                            child: pw.Text(
                              '${report.cashSpendPct.toStringAsFixed(1)}%',
                              style: pw.TextStyle(fontSize: 7.5, fontWeight: pw.FontWeight.bold, color: colorWarning),
                            ),
                          ),
                        ],
                      ),
                      pw.SizedBox(height: 6),
                      pw.Divider(color: borderSubtle, thickness: 0.5),
                      pw.SizedBox(height: 4),
                      if (sortedPaymentMethods.isEmpty)
                        pw.Text('No payment method data', style: pw.TextStyle(fontSize: 7.5, color: textMuted))
                      else
                        ...sortedPaymentMethods.take(4).map((pm) => pw.Padding(
                              padding: const pw.EdgeInsets.only(bottom: 3.5),
                              child: pw.Row(
                                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                                children: [
                                  pw.Text(pm.key, style: pw.TextStyle(fontSize: 7.5, color: textDark)),
                                  pw.Text(
                                    Formatters.formatCurrency(pm.value, symbol: effectiveSymbol),
                                    style: pw.TextStyle(fontSize: 7.5, fontWeight: pw.FontWeight.bold, color: textDark),
                                  ),
                                ],
                              ),
                            )),
                    ],
                  ),
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 12),

          // ── SECTION 5: Comprehensive Itemized Transaction Ledger ────────
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Row(
                children: [
                  pw.Container(
                    width: 3,
                    height: 11,
                    decoration: pw.BoxDecoration(
                      color: brandDark,
                      borderRadius: pw.BorderRadius.circular(2),
                    ),
                  ),
                  pw.SizedBox(width: 6),
                  pw.Text(
                    'ITEMIZED TRANSACTION LEDGER',
                    style: pw.TextStyle(
                      fontSize: 9,
                      fontWeight: pw.FontWeight.bold,
                      color: brandDark,
                      letterSpacing: 0.6,
                    ),
                  ),
                ],
              ),
              pw.Container(
                padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: pw.BoxDecoration(
                  color: bgLight,
                  borderRadius: pw.BorderRadius.circular(4),
                  border: pw.Border.all(color: borderSubtle, width: 0.6),
                ),
                child: pw.Text(
                  '${sortedTxs.length} records in period',
                  style: pw.TextStyle(
                    fontSize: 7.5,
                    color: textMuted,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 6),

          if (sortedTxs.isEmpty)
            pw.Container(
              padding: const pw.EdgeInsets.all(20),
              alignment: pw.Alignment.center,
              decoration: pw.BoxDecoration(
                color: bgLight,
                borderRadius: pw.BorderRadius.circular(8),
                border: pw.Border.all(color: borderSubtle),
              ),
              child: pw.Text(
                'No transactions recorded for this period.',
                style: pw.TextStyle(fontSize: 9, color: textMuted),
              ),
            )
          else
            pw.Table(
              border: pw.TableBorder.all(color: borderSubtle, width: 0.5),
              columnWidths: const {
                0: pw.FixedColumnWidth(54), // Date
                1: pw.FlexColumnWidth(3.0), // Description
                2: pw.FlexColumnWidth(1.8), // Category
                3: pw.FlexColumnWidth(1.6), // Payment
                4: pw.FixedColumnWidth(50), // Type
                5: pw.FlexColumnWidth(2.0), // Amount
              },
              children: [
                // Table Header Row
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: brandDark),
                  children: [
                    _buildTableCell('DATE', isHeader: true),
                    _buildTableCell('DESCRIPTION / PAYEE', isHeader: true),
                    _buildTableCell('CATEGORY', isHeader: true),
                    _buildTableCell('PAYMENT', isHeader: true),
                    _buildTableCell('TYPE', isHeader: true, alignRight: true),
                    _buildTableCell('AMOUNT', isHeader: true, alignRight: true),
                  ],
                ),
                // Ledger Data Rows
                ...sortedTxs.asMap().entries.map((entry) {
                  final index = entry.key;
                  final t = entry.value;
                  final isEven = index % 2 == 0;
                  final isIncome = t.type == TransactionType.income;

                  return pw.TableRow(
                    decoration: pw.BoxDecoration(
                      color: isEven ? PdfColors.white : bgLight,
                    ),
                    children: [
                      _buildTableCell(Formatters.formatShortDate(t.date)),
                      _buildTableCell(
                        t.description.isNotEmpty ? t.description : 'Transaction',
                        subText: (t.notes != null && t.notes!.isNotEmpty) ? t.notes : null,
                      ),
                      _buildTableCell(t.category),
                      _buildTableCell(t.paymentMethod),
                      _buildTableCell(
                        isIncome ? 'INCOME' : 'EXPENSE',
                        textColor: isIncome ? colorIncome : colorExpense,
                        alignRight: true,
                        isBold: true,
                      ),
                      _buildTableCell(
                        '${isIncome ? '+' : '-'} ${Formatters.formatCurrency(t.amount, symbol: effectiveSymbol)}',
                        textColor: isIncome ? colorIncome : colorExpense,
                        alignRight: true,
                        isBold: true,
                      ),
                    ],
                  );
                }),
                // Ledger Summary Footer Row
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: PdfColor.fromHex('#EEF2FF')),
                  children: [
                    _buildTableCell('TOTALS', isBold: true),
                    _buildTableCell('${sortedTxs.length} Transactions', isBold: true),
                    _buildTableCell('', isBold: true),
                    _buildTableCell('', isBold: true),
                    _buildTableCell('NET', isBold: true, alignRight: true),
                    _buildTableCell(
                      Formatters.formatCurrency(report.netSavings, symbol: effectiveSymbol),
                      textColor: report.netSavings >= 0 ? colorSavings : colorExpense,
                      alignRight: true,
                      isBold: true,
                    ),
                  ],
                ),
              ],
            ),
        ],
      ),
    );

    final prefix = monthTitle != null
        ? 'Pocketify_Statement_${monthTitle.replaceAll(' ', '_')}'
        : 'Pocketify_Statement';
    final fileName = '${prefix}_${DateTime.now().millisecondsSinceEpoch}.pdf';

    await Printing.layoutPdf(
      name: fileName,
      onLayout: (PdfPageFormat format) async => pdf.save(),
    );
  }

  // ── Helper Widgets for PDF Construction ───────────────────────────────────

  static pw.Widget _buildMetaRow(String label, String value, {bool isBold = false}) {
    return pw.Row(
      children: [
        pw.SizedBox(
          width: 70,
          child: pw.Text(
            '$label:',
            style: pw.TextStyle(fontSize: 8, color: PdfColor.fromHex('#64748B')),
          ),
        ),
        pw.Expanded(
          child: pw.Text(
            value,
            style: pw.TextStyle(
              fontSize: 8.5,
              fontWeight: isBold ? pw.FontWeight.bold : pw.FontWeight.normal,
              color: PdfColor.fromHex('#1E293B'),
            ),
          ),
        ),
      ],
    );
  }

  static pw.Widget _buildHeroKpiCard({
    required String title,
    required String subtitle,
    required String value,
    required PdfColor accentColor,
    required PdfColor bgColor,
    required PdfColor borderColor,
  }) {
    return pw.Expanded(
      child: pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        decoration: pw.BoxDecoration(
          color: bgColor,
          borderRadius: pw.BorderRadius.circular(8),
          border: pw.Border.all(color: borderColor, width: 0.8),
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              title,
              style: pw.TextStyle(
                fontSize: 6.5,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.grey700,
                letterSpacing: 0.3,
              ),
            ),
            pw.SizedBox(height: 3),
            pw.Text(
              value,
              style: pw.TextStyle(
                fontSize: 10.5,
                fontWeight: pw.FontWeight.bold,
                color: accentColor,
              ),
            ),
            pw.SizedBox(height: 2),
            pw.Text(
              subtitle,
              style: pw.TextStyle(
                fontSize: 6.5,
                color: PdfColors.grey600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  static pw.Widget _buildBudgetMetricTile({
    required String label,
    required String value,
    required PdfColor textColor,
    required PdfColor bgColor,
  }) {
    return pw.Expanded(
      child: pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: pw.BoxDecoration(
          color: bgColor,
          borderRadius: pw.BorderRadius.circular(6),
          border: pw.Border.all(color: PdfColor.fromHex('#E2E8F0'), width: 0.8),
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              label,
              style: pw.TextStyle(
                fontSize: 6,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.grey600,
              ),
            ),
            pw.SizedBox(height: 2),
            pw.Text(
              value,
              style: pw.TextStyle(
                fontSize: 9.5,
                fontWeight: pw.FontWeight.bold,
                color: textColor,
              ),
            ),
          ],
        ),
      ),
    );
  }

  static pw.Widget _buildTableCell(
    String text, {
    String? subText,
    bool isHeader = false,
    bool alignRight = false,
    bool isBold = false,
    PdfColor? textColor,
  }) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4.5),
      child: pw.Column(
        crossAxisAlignment: alignRight ? pw.CrossAxisAlignment.end : pw.CrossAxisAlignment.start,
        mainAxisSize: pw.MainAxisSize.min,
        children: [
          pw.Text(
            text,
            textAlign: alignRight ? pw.TextAlign.right : pw.TextAlign.left,
            style: pw.TextStyle(
              fontSize: isHeader ? 7 : 7.5,
              fontWeight: isHeader || isBold ? pw.FontWeight.bold : pw.FontWeight.normal,
              color: isHeader
                  ? PdfColors.white
                  : (textColor ?? PdfColors.black),
            ),
          ),
          if (subText != null && subText.isNotEmpty) ...[
            pw.SizedBox(height: 1),
            pw.Text(
              subText,
              textAlign: alignRight ? pw.TextAlign.right : pw.TextAlign.left,
              style: pw.TextStyle(
                fontSize: 6,
                color: PdfColors.grey600,
                fontStyle: pw.FontStyle.italic,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
