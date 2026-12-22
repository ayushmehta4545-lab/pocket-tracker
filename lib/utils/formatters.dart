import 'package:intl/intl.dart';

class Formatters {
  static String formatCurrency(double amount, {String symbol = '₹'}) {
    final cleanSymbol = symbol.trim().isEmpty ? '' : '$symbol ';
    final formatter = NumberFormat.currency(
      symbol: cleanSymbol,
      decimalDigits: amount % 1 == 0 ? 0 : 2,
    );
    return formatter.format(amount).trim();
  }

  static String formatDate(DateTime date) {
    return DateFormat('dd MMM yyyy').format(date);
  }

  static String formatShortDate(DateTime date) {
    return DateFormat('d MMM').format(date);
  }

  static String formatShortDateTime(DateTime date) {
    return DateFormat('d MMM, h:mm a').format(date);
  }

  static String formatDateTime(DateTime date) {
    return DateFormat('dd MMM yyyy, h:mm a').format(date);
  }

  static String formatTime(DateTime date) {
    return DateFormat('h:mm a').format(date);
  }

  static String formatMonthYear(DateTime date) {
    return DateFormat('MMMM yyyy').format(date);
  }

  static String formatCompactCurrency(double amount, {String symbol = '₹'}) {
    if (amount.abs() >= 1000000) {
      return '$symbol${(amount / 1000000).toStringAsFixed(1)}M';
    } else if (amount.abs() >= 1000) {
      final k = amount / 1000;
      return '$symbol${k % 1 == 0 ? k.toInt() : k.toStringAsFixed(1)}k';
    } else {
      return '$symbol${amount % 1 == 0 ? amount.toInt() : (amount.toStringAsFixed(2).replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), ''))}';
    }
  }

  static String formatPercentage(double value, {int maxDecimals = 2}) {
    if (value % 1 == 0) {
      return '${value.toInt()}%';
    }
    final formatted = value.toStringAsFixed(maxDecimals);
    return '${formatted.replaceAll(RegExp(r'\.?0+$'), '')}%';
  }
}
