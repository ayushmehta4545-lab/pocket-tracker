import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:expense_tracker/models/budget_model.dart';
import 'package:expense_tracker/providers/budget_provider.dart';
import 'package:expense_tracker/services/local_storage_service.dart';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    Hive.init('./test_hive_budget');
    await Hive.openBox(LocalStorageService.transactionsBoxName);
    await Hive.openBox(LocalStorageService.categoriesBoxName);
    await Hive.openBox(LocalStorageService.budgetsBoxName);
    await Hive.openBox(LocalStorageService.savingsBoxName);
    await Hive.openBox(LocalStorageService.settingsBoxName);
    await Hive.openBox(LocalStorageService.usersBoxName);
  });

  tearDownAll(() async {
    await Hive.deleteFromDisk();
  });

  setUp(() async {
    final box = Hive.box(LocalStorageService.budgetsBoxName);
    await box.clear();
  });

  group('BudgetModel Percentage Serialization Tests', () {
    test('BudgetModel toMap and fromMap preserves allocationPercentage', () {
      final model = BudgetModel(
        id: 'b_grocery_1',
        uid: 'user_1',
        category: 'Grocery',
        monthlyLimit: 6000.0,
        allocationPercentage: 20.0,
      );

      final map = model.toMap();
      expect(map['allocationPercentage'], 20.0);

      final deserialized = BudgetModel.fromMap(map);
      expect(deserialized.id, 'b_grocery_1');
      expect(deserialized.category, 'Grocery');
      expect(deserialized.monthlyLimit, 6000.0);
      expect(deserialized.allocationPercentage, 20.0);
    });
  });

  group('Dynamic Category Budget Reallocation Tests', () {
    test('Auto-allocate budget sets initial percentages and amounts', () async {
      final provider = BudgetProvider();
      await provider.autoAllocateBudgets(
        30000.0,
        categoryPercentages: {
          'Grocery': 20.0,
          'Bills': 15.0,
          'Travel': 15.0,
          'Food': 15.0,
          'Shopping': 10.0,
          'Entertainment': 5.0,
          'Investment': 20.0,
        },
      );

      final overall = provider.budgets.firstWhere((b) => b.category.toLowerCase() == 'overall');
      expect(overall.monthlyLimit, 30000.0);

      final grocery = provider.budgets.firstWhere((b) => b.category == 'Grocery');
      expect(grocery.monthlyLimit, 6000.0);
      expect(grocery.allocationPercentage, 20.0);

      final food = provider.budgets.firstWhere((b) => b.category == 'Food');
      expect(food.monthlyLimit, 4500.0);
      expect(food.allocationPercentage, 15.0);

      final investment = provider.budgets.firstWhere((b) => b.category == 'Investment');
      expect(investment.monthlyLimit, 6000.0);
      expect(investment.allocationPercentage, 20.0);
    });

    test('Changing overall monthly budget in between of month scales all category allocations automatically', () async {
      final provider = BudgetProvider();
      
      // Step 1: Initial budget setup of ₹30,000
      await provider.autoAllocateBudgets(
        30000.0,
        categoryPercentages: {
          'Grocery': 20.0,
          'Bills': 15.0,
          'Travel': 15.0,
          'Food': 15.0,
          'Shopping': 10.0,
          'Entertainment': 5.0,
          'Investment': 20.0,
        },
      );

      // Verify initial limits
      expect(provider.budgets.firstWhere((b) => b.category == 'Grocery').monthlyLimit, 6000.0);
      expect(provider.budgets.firstWhere((b) => b.category == 'Food').monthlyLimit, 4500.0);

      // Step 2: Mid-month change of Overall budget to ₹50,000
      await provider.updateOverallBudget(50000.0);

      // Verify Overall limit is ₹50,000
      final overall = provider.budgets.firstWhere((b) => b.category.toLowerCase() == 'overall');
      expect(overall.monthlyLimit, 50000.0);

      // Verify every category limit dynamically changed according to allocated percentage
      final grocery = provider.budgets.firstWhere((b) => b.category == 'Grocery');
      expect(grocery.monthlyLimit, 10000.0); // 20% of 50,000
      expect(grocery.allocationPercentage, 20.0);

      final food = provider.budgets.firstWhere((b) => b.category == 'Food');
      expect(food.monthlyLimit, 7500.0); // 15% of 50,000
      expect(food.allocationPercentage, 15.0);

      final shopping = provider.budgets.firstWhere((b) => b.category == 'Shopping');
      expect(shopping.monthlyLimit, 5000.0); // 10% of 50,000
      expect(shopping.allocationPercentage, 10.0);

      final entertainment = provider.budgets.firstWhere((b) => b.category == 'Entertainment');
      expect(entertainment.monthlyLimit, 2500.0); // 5% of 50,000
      expect(entertainment.allocationPercentage, 5.0);

      final investment = provider.budgets.firstWhere((b) => b.category == 'Investment');
      expect(investment.monthlyLimit, 10000.0); // 20% of 50,000
      expect(investment.allocationPercentage, 20.0);

      // Total category budget should equal ₹50,000 (100% allocated: 20+15+15+15+10+5+20)
      expect(provider.totalAllocatedCategoryBudget, 50000.0);
    });

    test('Downscaling overall monthly budget scales category allocations down proportionally', () async {
      final provider = BudgetProvider();
      
      // Step 1: Initial budget setup of ₹40,000
      await provider.autoAllocateBudgets(
        40000.0,
        categoryPercentages: {
          'Grocery': 25.0,
          'Food': 25.0,
          'Bills': 50.0,
        },
      );

      // Step 2: Change Overall budget down to ₹20,000
      await provider.updateOverallBudget(20000.0);

      expect(provider.budgets.firstWhere((b) => b.category == 'Grocery').monthlyLimit, 5000.0); // 25% of 20k
      expect(provider.budgets.firstWhere((b) => b.category == 'Food').monthlyLimit, 5000.0); // 25% of 20k
      expect(provider.budgets.firstWhere((b) => b.category == 'Bills').monthlyLimit, 10000.0); // 50% of 20k
    });

    test('Transferring budget updates limits and recalculates allocation percentages', () async {
      final provider = BudgetProvider();
      await provider.autoAllocateBudgets(
        20000.0,
        categoryPercentages: {
          'Grocery': 50.0, // 10,000
          'Food': 50.0,    // 10,000
        },
      );

      // Transfer 2,000 from Grocery to Food
      final transferred = await provider.transferBudget(
        fromCategory: 'Grocery',
        toCategory: 'Food',
        amount: 2000.0,
      );

      expect(transferred, isTrue);

      final grocery = provider.budgets.firstWhere((b) => b.category == 'Grocery');
      expect(grocery.monthlyLimit, 8000.0);
      expect(grocery.allocationPercentage, 40.0); // 8,000 / 20,000 = 40%

      final food = provider.budgets.firstWhere((b) => b.category == 'Food');
      expect(food.monthlyLimit, 12000.0);
      expect(food.allocationPercentage, 60.0); // 12,000 / 20,000 = 60%

      // Now change overall budget to ₹40,000
      await provider.updateOverallBudget(40000.0);

      // Grocery should become 40% of 40k = 16k
      expect(provider.budgets.firstWhere((b) => b.category == 'Grocery').monthlyLimit, 16000.0);
      // Food should become 60% of 40k = 24k
      expect(provider.budgets.firstWhere((b) => b.category == 'Food').monthlyLimit, 24000.0);
    });
  });
}
