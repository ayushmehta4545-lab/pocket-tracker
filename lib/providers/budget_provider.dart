import 'package:flutter/material.dart';
import '../models/budget_model.dart';
import '../models/category_model.dart';
import '../models/transaction_model.dart';
import '../services/local_storage_service.dart';

class BudgetStatus {
  final BudgetModel budget;
  final double spent;

  BudgetStatus({required this.budget, required this.spent});

  double get remaining => budget.monthlyLimit - spent;
  double get percentage => budget.monthlyLimit > 0 ? (spent / budget.monthlyLimit) : 0.0;
  bool get isExceeded => spent > budget.monthlyLimit;
  bool get isWarning => percentage >= 0.8 && percentage <= 1.0;
}

class UnbudgetedCategoryStatus {
  final String category;
  final double spent;
  final int transactionCount;

  UnbudgetedCategoryStatus({
    required this.category,
    required this.spent,
    required this.transactionCount,
  });
}

class BudgetProvider extends ChangeNotifier {
  List<BudgetModel> _budgets = [];

  String? _activeUid;
  DateTime _selectedMonth = DateTime(DateTime.now().year, DateTime.now().month, 1);

  List<BudgetModel> get budgets => _budgets;
  DateTime get selectedMonth => _selectedMonth;

  bool get isCurrentMonth {
    final now = DateTime.now();
    return _selectedMonth.year == now.year && _selectedMonth.month == now.month;
  }

  bool get isPastMonth {
    final now = DateTime.now();
    final currentFirst = DateTime(now.year, now.month, 1);
    return _selectedMonth.isBefore(currentFirst);
  }

  bool get isFutureMonth {
    final now = DateTime.now();
    final currentFirst = DateTime(now.year, now.month, 1);
    return _selectedMonth.isAfter(currentFirst);
  }

  BudgetProvider() {
    loadBudgets();
  }

  void setSelectedMonth(DateTime date) {
    _selectedMonth = DateTime(date.year, date.month, 1);
    notifyListeners();
  }

  void previousMonth() {
    _selectedMonth = DateTime(_selectedMonth.year, _selectedMonth.month - 1, 1);
    notifyListeners();
  }

  void nextMonth() {
    _selectedMonth = DateTime(_selectedMonth.year, _selectedMonth.month + 1, 1);
    notifyListeners();
  }

  void resetToCurrentMonth() {
    final now = DateTime.now();
    _selectedMonth = DateTime(now.year, now.month, 1);
    notifyListeners();
  }

  void loadForUser(String? uid) {
    _activeUid = uid;
    loadBudgets();
  }

  void loadBudgets() {
    _budgets = LocalStorageService.getBudgets(uid: _activeUid);
    notifyListeners();
  }

  // Total allocated to individual categories (excluding 'Overall')
  double get totalAllocatedCategoryBudget {
    return _budgets
        .where((b) => b.category.toLowerCase() != 'overall')
        .fold(0.0, (sum, b) => sum + b.monthlyLimit);
  }

  /// Checks whether a given category is configured to deduct from monthly budget.
  bool shouldCategoryDeductFromBudget(String categoryName, [List<CategoryModel>? categories]) {
    final catList = categories ?? LocalStorageService.getCategories();
    final match = catList.firstWhere(
      (c) => c.name.toLowerCase() == categoryName.toLowerCase(),
      orElse: () => CategoryModel(
        id: '',
        uid: '',
        name: categoryName,
        iconCodePoint: 0,
        colorValue: 0,
        deductFromBudget: categoryName.toLowerCase() != 'debt / repayment' &&
            categoryName.toLowerCase() != 'money given / lent',
      ),
    );
    return match.deductFromBudget;
  }

  // Get overall monthly budget status for a given month (defaults to _selectedMonth)
  BudgetStatus getOverallBudgetStatus(
    List<TransactionModel> transactions, {
    DateTime? month,
    List<CategoryModel>? categories,
  }) {
    final targetMonth = month ?? _selectedMonth;
    final catList = categories ?? LocalStorageService.getCategories();

    final targetExpenses = transactions.where((t) =>
        t.type == TransactionType.expense &&
        shouldCategoryDeductFromBudget(t.category, catList) &&
        t.date.year == targetMonth.year &&
        t.date.month == targetMonth.month).toList();

    final totalSpent = targetExpenses.fold(0.0, (sum, t) => sum + t.amount);

    final overallMatch = _budgets.firstWhere(
      (b) => b.category.toLowerCase() == 'overall',
      orElse: () {
        return BudgetModel(
          id: 'b_overall_default',
          uid: 'local_user',
          category: 'Overall',
          monthlyLimit: totalAllocatedCategoryBudget,
        );
      },
    );

    return BudgetStatus(budget: overallMatch, spent: totalSpent);
  }

  // Unallocated Buffer: Overall Budget - Sum of Category Allocations
  double getUnallocatedBuffer(double overallLimit) {
    final diff = overallLimit - totalAllocatedCategoryBudget;
    return diff < 0 ? 0.0 : diff;
  }

  // Allocation Percentage: Ratio of Category Allocations vs Overall Limit
  double getAllocationRatio(double overallLimit) {
    if (overallLimit <= 0) return 0.0;
    final ratio = totalAllocatedCategoryBudget / overallLimit;
    return ratio > 1.0 ? 1.0 : ratio;
  }

  // Get category-wise budget statuses for a given month (defaults to _selectedMonth)
  List<BudgetStatus> getCategoryBudgetStatuses(
    List<TransactionModel> transactions, {
    DateTime? month,
    List<CategoryModel>? categories,
  }) {
    final targetMonth = month ?? _selectedMonth;
    final catList = categories ?? LocalStorageService.getCategories();

    final targetExpenses = transactions.where((t) =>
        t.type == TransactionType.expense &&
        shouldCategoryDeductFromBudget(t.category, catList) &&
        t.date.year == targetMonth.year &&
        t.date.month == targetMonth.month).toList();

    final categoryBudgets = _budgets.where((b) => b.category.toLowerCase() != 'overall').toList();

    return categoryBudgets.map((budget) {
      final spent = targetExpenses
          .where((t) => t.category.toLowerCase() == budget.category.toLowerCase())
          .fold(0.0, (sum, t) => sum + t.amount);

      return BudgetStatus(budget: budget, spent: spent);
    }).toList();
  }

  // Get categories that have expenses in the target month but NO budget limit assigned
  List<UnbudgetedCategoryStatus> getUnbudgetedCategories(
    List<TransactionModel> transactions, {
    DateTime? month,
    List<CategoryModel>? categories,
  }) {
    final targetMonth = month ?? _selectedMonth;
    final catList = categories ?? LocalStorageService.getCategories();

    final targetExpenses = transactions.where((t) =>
        t.type == TransactionType.expense &&
        shouldCategoryDeductFromBudget(t.category, catList) &&
        t.date.year == targetMonth.year &&
        t.date.month == targetMonth.month).toList();

    final budgetedCategoryNames = _budgets
        .map((b) => b.category.trim().toLowerCase())
        .toSet();

    final Map<String, List<TransactionModel>> unbudgetedGroup = {};
    for (final tx in targetExpenses) {
      final catKey = tx.category.trim();
      if (!budgetedCategoryNames.contains(catKey.toLowerCase()) &&
          catKey.toLowerCase() != 'overall') {
        unbudgetedGroup.putIfAbsent(catKey, () => []).add(tx);
      }
    }

    return unbudgetedGroup.entries.map((entry) {
      final total = entry.value.fold(0.0, (sum, t) => sum + t.amount);
      return UnbudgetedCategoryStatus(
        category: entry.key,
        spent: total,
        transactionCount: entry.value.length,
      );
    }).toList()
      ..sort((a, b) => b.spent.compareTo(a.spent));
  }

  // Get previous month actual spending per category (for auto-allocator presets)
  Map<String, double> getPreviousMonthCategorySpending(
    List<TransactionModel> transactions, {
    List<CategoryModel>? categories,
  }) {
    final prevMonth = DateTime(_selectedMonth.year, _selectedMonth.month - 1, 1);
    final catList = categories ?? LocalStorageService.getCategories();

    final prevExpenses = transactions.where((t) =>
        t.type == TransactionType.expense &&
        shouldCategoryDeductFromBudget(t.category, catList) &&
        t.date.year == prevMonth.year &&
        t.date.month == prevMonth.month).toList();

    final Map<String, double> spending = {};
    for (final tx in prevExpenses) {
      final key = tx.category.trim();
      spending[key] = (spending[key] ?? 0.0) + tx.amount;
    }
    return spending;
  }

  // Transfer budget amount from one category to another
  Future<bool> transferBudget({
    required String fromCategory,
    required String toCategory,
    required double amount,
  }) async {
    if (amount <= 0 || fromCategory.toLowerCase() == toCategory.toLowerCase()) {
      return false;
    }

    final fromIndex = _budgets.indexWhere((b) => b.category.toLowerCase() == fromCategory.toLowerCase());
    final toIndex = _budgets.indexWhere((b) => b.category.toLowerCase() == toCategory.toLowerCase());

    if (fromIndex == -1) return false;

    final fromBudget = _budgets[fromIndex];
    if (fromBudget.monthlyLimit < amount) return false;

    final overallMatch = _budgets.firstWhere(
      (b) => b.category.toLowerCase() == 'overall',
      orElse: () => BudgetModel(id: '', uid: '', category: 'Overall', monthlyLimit: 0.0),
    );
    final overallLimit = overallMatch.monthlyLimit;

    final newFromLimit = fromBudget.monthlyLimit - amount;
    final double? newFromPct = overallLimit > 0
        ? (newFromLimit / overallLimit) * 100.0
        : fromBudget.allocationPercentage;

    await setBudget(BudgetModel(
      id: fromBudget.id,
      uid: fromBudget.uid,
      category: fromBudget.category,
      monthlyLimit: newFromLimit,
      allocationPercentage: newFromPct,
    ));

    if (toIndex != -1) {
      final toBudget = _budgets[toIndex];
      final newToLimit = toBudget.monthlyLimit + amount;
      final double? newToPct = overallLimit > 0
          ? (newToLimit / overallLimit) * 100.0
          : toBudget.allocationPercentage;

      await setBudget(BudgetModel(
        id: toBudget.id,
        uid: toBudget.uid,
        category: toBudget.category,
        monthlyLimit: newToLimit,
        allocationPercentage: newToPct,
      ));
    } else {
      final userUid = _activeUid ?? 'local_user';
      final double? newToPct = overallLimit > 0
          ? (amount / overallLimit) * 100.0
          : null;

      await setBudget(BudgetModel(
        id: 'b_${toCategory.toLowerCase()}_$userUid',
        uid: userUid,
        category: toCategory,
        monthlyLimit: amount,
        allocationPercentage: newToPct,
      ));
    }

    loadBudgets();
    return true;
  }

  /// Returns the assigned or calculated allocation percentage for a category.
  double getCategoryAllocationPercentage(String categoryName) {
    final match = _budgets.firstWhere(
      (b) => b.category.toLowerCase() == categoryName.toLowerCase(),
      orElse: () => BudgetModel(id: '', uid: '', category: categoryName, monthlyLimit: 0.0),
    );
    if (match.allocationPercentage != null && match.allocationPercentage! > 0) {
      return match.allocationPercentage!;
    }
    final overallMatch = _budgets.firstWhere(
      (b) => b.category.toLowerCase() == 'overall',
      orElse: () => BudgetModel(id: '', uid: '', category: 'Overall', monthlyLimit: 0.0),
    );
    if (overallMatch.monthlyLimit > 0) {
      return (match.monthlyLimit / overallMatch.monthlyLimit) * 100.0;
    }
    final totalAllocated = totalAllocatedCategoryBudget;
    if (totalAllocated > 0) {
      return (match.monthlyLimit / totalAllocated) * 100.0;
    }
    return 0.0;
  }

  /// Convenience method to update the overall monthly budget and dynamically
  /// scale all category budgets according to their allocated percentages.
  Future<void> updateOverallBudget(double newOverallLimit) async {
    final userUid = _activeUid ?? 'local_user';
    await setBudget(BudgetModel(
      id: 'b_overall_$userUid',
      uid: userUid,
      category: 'Overall',
      monthlyLimit: newOverallLimit,
      allocationPercentage: 100.0,
    ));
  }

  // Save or update a budget limit
  Future<void> setBudget(BudgetModel budget) async {
    final isOverall = budget.category.toLowerCase() == 'overall';
    final userUid = _activeUid ?? 'local_user';

    if (isOverall) {
      final double newOverallLimit = budget.monthlyLimit;
      final overallIndex = _budgets.indexWhere((b) => b.category.toLowerCase() == 'overall');
      final double oldOverallLimit = overallIndex != -1 ? _budgets[overallIndex].monthlyLimit : 0.0;
      final String overallId = overallIndex != -1 ? _budgets[overallIndex].id : 'b_overall_$userUid';

      // 1. Save / Update Overall budget limit
      final overallToSave = BudgetModel(
        id: overallId,
        uid: budget.uid.isNotEmpty ? budget.uid : userUid,
        category: 'Overall',
        monthlyLimit: newOverallLimit,
        allocationPercentage: 100.0,
      );
      await LocalStorageService.saveBudget(overallToSave);

      // 2. Automatically scale and synchronize all individual category allocations
      // based on their allocated percentages!
      final categoryBudgets = _budgets.where((b) => b.category.toLowerCase() != 'overall').toList();
      final double totalAllocated = totalAllocatedCategoryBudget;

      for (final catBudget in categoryBudgets) {
        double pct;
        if (catBudget.allocationPercentage != null && catBudget.allocationPercentage! > 0) {
          pct = catBudget.allocationPercentage!;
        } else if (oldOverallLimit > 0) {
          pct = (catBudget.monthlyLimit / oldOverallLimit) * 100.0;
        } else if (totalAllocated > 0) {
          pct = (catBudget.monthlyLimit / totalAllocated) * 100.0;
        } else {
          pct = 0.0;
        }

        final double newCategoryLimit = (newOverallLimit * (pct / 100.0)).roundToDouble();
        final updatedCatBudget = BudgetModel(
          id: catBudget.id,
          uid: catBudget.uid,
          category: catBudget.category,
          monthlyLimit: newCategoryLimit,
          allocationPercentage: pct,
        );
        await LocalStorageService.saveBudget(updatedCatBudget);
      }
    } else {
      // Individual category budget is being saved/updated
      final existingIndex = _budgets.indexWhere((b) => b.category.toLowerCase() == budget.category.toLowerCase());
      final overallMatch = _budgets.firstWhere(
        (b) => b.category.toLowerCase() == 'overall',
        orElse: () => BudgetModel(id: '', uid: '', category: 'Overall', monthlyLimit: 0.0),
      );
      final double overallLimit = overallMatch.monthlyLimit;

      double? calculatedPct = budget.allocationPercentage;
      if (calculatedPct == null && overallLimit > 0) {
        calculatedPct = (budget.monthlyLimit / overallLimit) * 100.0;
      }

      BudgetModel toSave;
      if (existingIndex != -1) {
        final oldId = _budgets[existingIndex].id;
        toSave = BudgetModel(
          id: oldId,
          uid: budget.uid.isNotEmpty ? budget.uid : userUid,
          category: budget.category,
          monthlyLimit: budget.monthlyLimit,
          allocationPercentage: calculatedPct,
        );
      } else {
        toSave = BudgetModel(
          id: budget.id.isNotEmpty ? budget.id : 'b_${budget.category.toLowerCase()}_$userUid',
          uid: budget.uid.isNotEmpty ? budget.uid : userUid,
          category: budget.category,
          monthlyLimit: budget.monthlyLimit,
          allocationPercentage: calculatedPct,
        );
      }
      await LocalStorageService.saveBudget(toSave);
    }
    loadBudgets();
  }

  // Smart Auto Budget Allocator with custom category percentages
  Future<void> autoAllocateBudgets(
    double overallLimit, {
    Map<String, double>? categoryPercentages,
  }) async {
    if (overallLimit <= 0) return;

    final userUid = _activeUid ?? 'local_user';

    // Save Overall Limit
    final overallIndex = _budgets.indexWhere((b) => b.category.toLowerCase() == 'overall');
    final overallId = overallIndex != -1 ? _budgets[overallIndex].id : 'b_overall_$userUid';
    await LocalStorageService.saveBudget(BudgetModel(
      id: overallId,
      uid: userUid,
      category: 'Overall',
      monthlyLimit: overallLimit,
      allocationPercentage: 100.0,
    ));

    final percentages = categoryPercentages ?? {
      'Grocery': 20.0,
      'Bills': 15.0,
      'Travel': 15.0,
      'Food': 15.0,
      'Shopping': 10.0,
      'Entertainment': 5.0,
      'Investment': 20.0,
    };

    for (final entry in percentages.entries) {
      final allocatedAmount = (overallLimit * (entry.value / 100.0)).roundToDouble();
      final catIndex = _budgets.indexWhere((b) => b.category.toLowerCase() == entry.key.toLowerCase());
      final catId = catIndex != -1 ? _budgets[catIndex].id : 'b_${entry.key.toLowerCase()}_$userUid';
      await LocalStorageService.saveBudget(BudgetModel(
        id: catId,
        uid: userUid,
        category: entry.key,
        monthlyLimit: allocatedAmount,
        allocationPercentage: entry.value,
      ));
    }
    loadBudgets();
  }

  // Clear all category budget allocations to start completely fresh
  Future<void> clearAllBudgets() async {
    for (final b in List<BudgetModel>.from(_budgets)) {
      await LocalStorageService.deleteBudget(b.id);
    }
    loadBudgets();
  }

  Future<void> deleteBudget(String id) async {
    await LocalStorageService.deleteBudget(id);
    loadBudgets();
  }
}
