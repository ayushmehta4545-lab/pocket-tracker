import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../models/transaction_model.dart';
import '../../providers/transaction_provider.dart';
import '../../providers/category_provider.dart';
import '../../providers/auth_provider.dart';
import '../../providers/theme_currency_provider.dart';
import '../../services/local_storage_service.dart';
import '../../services/sms_parser_service.dart';
import '../../services/smart_categorizer_service.dart';
import '../../utils/constants.dart';
import '../../utils/formatters.dart';
import '../../widgets/transaction_notification.dart';
import '../../widgets/category_icon_widget.dart';

class AddEditTransactionScreen extends StatefulWidget {
  final bool isExpense;
  final TransactionModel? transactionToEdit;

  const AddEditTransactionScreen({
    super.key,
    this.isExpense = true,
    this.transactionToEdit,
  });

  @override
  State<AddEditTransactionScreen> createState() => _AddEditTransactionScreenState();
}

class _AddEditTransactionScreenState extends State<AddEditTransactionScreen> {
  final _formKey = GlobalKey<FormState>();
  late bool _isExpense;

  late TextEditingController _amountController;
  late TextEditingController _descriptionController; // Title / Merchant
  late TextEditingController _notesController; // Notes for what it was for

  String _selectedCategory = 'Food';
  String _selectedPaymentMethod = 'UPI';
  String? _selectedCardLast4;
  DateTime _selectedDate = DateTime.now();
  bool _isRecurring = false;
  String? _receiptPath;

  @override
  void initState() {
    super.initState();
    _isExpense = widget.isExpense;
    final edit = widget.transactionToEdit;

    _amountController = TextEditingController(
      text: edit != null
          ? (edit.amount % 1 == 0
              ? edit.amount.toInt().toString()
              : edit.amount.toString())
          : '',
    );
    _descriptionController = TextEditingController(text: edit?.description ?? '');
    _notesController = TextEditingController(text: edit?.notes ?? '');
    _descriptionController.addListener(_onDescriptionChanged);

    if (edit != null) {
      _selectedCategory = edit.category;
      _selectedPaymentMethod = edit.paymentMethod;
      _selectedDate = edit.date;
      _isRecurring = edit.isRecurring;
      _receiptPath = edit.receiptPath;
    } else {
      _selectedCategory = _isExpense ? 'Food' : 'Salary';
      _checkClipboardAutoDetect();
    }
  }

  void _onDescriptionChanged() {
    final text = _descriptionController.text;
    final predicted = SmartCategorizerService.predictCategory(text, isExpense: _isExpense);
    if (predicted != null && predicted != _selectedCategory) {
      setState(() {
        _selectedCategory = predicted;
      });
    }
  }

  void _checkClipboardAutoDetect() async {
    try {
      final clipboardData = await Clipboard.getData(Clipboard.kTextPlain);
      final text = clipboardData?.text;
      if (text != null && text.isNotEmpty && text.length < 500) {
        final result = SMSParserService.parseSMS(text);
        if (result != null && mounted) {
          setState(() {
            _amountController.text = result.amount % 1 == 0
                ? result.amount.toInt().toString()
                : result.amount.toString();
            _isExpense = result.type == TransactionType.expense;
            _selectedCategory = result.category;
            _selectedPaymentMethod = result.paymentMethod;
            _descriptionController.text = result.merchant;
          });
        }
      }
    } catch (_) {
      // Ignore clipboard read errors gracefully
    }
  }

  @override
  void dispose() {
    _descriptionController.removeListener(_onDescriptionChanged);
    _amountController.dispose();
    _descriptionController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _pickDateTime() async {
    final pickedDate = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(2030),
    );

    if (pickedDate != null && mounted) {
      final pickedTime = await showTimePicker(
        context: context,
        initialTime: TimeOfDay.fromDateTime(_selectedDate),
      );

      if (pickedTime != null && mounted) {
        setState(() {
          _selectedDate = DateTime(
            pickedDate.year,
            pickedDate.month,
            pickedDate.day,
            pickedTime.hour,
            pickedTime.minute,
          );
        });
      }
    }
  }

  Future<void> _saveForm() async {
    if (_formKey.currentState!.validate()) {
      final amount = double.parse(_amountController.text.trim());
      final txProvider = Provider.of<TransactionProvider>(context, listen: false);
      final authProvider = Provider.of<AuthProvider>(context, listen: false);
      final categoryProvider = Provider.of<CategoryProvider>(context, listen: false);

      final activeUid = authProvider.currentUser?.uid ?? 'local_user';

      final rawCategories = categoryProvider.categories;
      final categories = rawCategories.isNotEmpty ? rawCategories : AppConstants.defaultCategories;
      final matchingCategories = categories
          .where((c) => c.isIncome == !_isExpense)
          .where((c) => !['Business', 'Freelance', 'Rental Income', 'Rental'].contains(c.name))
          .toList();
      final filteredCategories = matchingCategories.isNotEmpty ? matchingCategories : categories;

      final saveCategory = filteredCategories.any((c) => c.name == _selectedCategory)
          ? _selectedCategory
          : (filteredCategories.isNotEmpty ? filteredCategories.first.name : 'Food');

      final rawDesc = _descriptionController.text.trim();
      String finalDesc = rawDesc;

      // If Credit Card was chosen and user picked a card, append card last4 tag
      if (_selectedPaymentMethod == 'Credit Card') {
        final rawCards = LocalStorageService.getCreditCards();
        final effectiveLast4 = _selectedCardLast4 ?? (rawCards.isNotEmpty ? (rawCards.first['last4'] as String?) : null);
        if (effectiveLast4 != null && effectiveLast4.isNotEmpty && !finalDesc.contains('••')) {
          finalDesc = finalDesc.isEmpty ? 'Credit Card ••$effectiveLast4' : '$finalDesc (Card ••$effectiveLast4)';
        }
      }

      final notesText = _notesController.text.trim();

      final transaction = TransactionModel(
        id: widget.transactionToEdit?.id ?? DateTime.now().millisecondsSinceEpoch.toString(),
        uid: widget.transactionToEdit?.uid ?? activeUid,
        type: _isExpense ? TransactionType.expense : TransactionType.income,
        amount: amount,
        category: saveCategory,
        paymentMethod: _selectedPaymentMethod,
        description: finalDesc.isNotEmpty ? finalDesc : saveCategory,
        notes: notesText.isNotEmpty ? notesText : null,
        receiptPath: _receiptPath,
        date: _selectedDate,
        isRecurring: _isRecurring,
      );

      if (widget.transactionToEdit == null) {
        await txProvider.addTransaction(transaction);
      } else {
        await txProvider.updateTransaction(transaction);
      }

      if (!mounted) return;

      Navigator.pop(context);

      if (context.mounted) {
        final currency = Provider.of<ThemeCurrencyProvider>(context, listen: false).currency;
        final isEditing = widget.transactionToEdit != null;
        TransactionNotification.show(
          context,
          title: isEditing
              ? (_isExpense ? 'Expense Updated' : 'Income Updated')
              : (_isExpense ? 'Expense Added' : 'Income Added'),
          amount: amount % 1 == 0
              ? amount.toInt().toString()
              : amount.toString(),
          category: saveCategory,
          currency: currency,
          type: _isExpense
              ? TransactionNotificationType.expense
              : TransactionNotificationType.income,
          description: finalDesc.isNotEmpty
              ? finalDesc
              : (notesText.isNotEmpty ? notesText : _selectedPaymentMethod),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final currency = Provider.of<ThemeCurrencyProvider>(context).currency;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final rawCategories = Provider.of<CategoryProvider>(context).categories;
    final categories = rawCategories.isNotEmpty ? rawCategories : AppConstants.defaultCategories;

    final matchingCategories = categories
        .where((c) => c.isIncome == !_isExpense)
        .where((c) => !['Business', 'Freelance', 'Rental Income', 'Rental'].contains(c.name))
        .toList();
    final filteredCategories = matchingCategories.isNotEmpty ? matchingCategories : categories;

    final currentCategory = filteredCategories.any((c) => c.name == _selectedCategory)
        ? _selectedCategory
        : (filteredCategories.isNotEmpty ? filteredCategories.first.name : 'Food');

    final currentPaymentMethod = AppConstants.paymentMethods.contains(_selectedPaymentMethod)
        ? _selectedPaymentMethod
        : AppConstants.paymentMethods.first;

    final cardBg = isDark ? const Color(0xFF1E1E2E) : Colors.white;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.transactionToEdit != null
              ? 'Edit Transaction'
              : (_isExpense ? 'Add Expense' : 'Add Income'),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        physics: const BouncingScrollPhysics(),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Type Toggle (Expense / Income)
              Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      onTap: () {
                        setState(() {
                          _isExpense = true;
                          final defaultExpenseCat = categories.firstWhere(
                            (c) => !c.isIncome,
                            orElse: () => categories.isNotEmpty ? categories.first : AppConstants.defaultCategories.first,
                          );
                          _selectedCategory = defaultExpenseCat.name;
                        });
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        decoration: BoxDecoration(
                          color: _isExpense ? const Color(0xFFFF7675) : (isDark ? const Color(0xFF28293D) : Colors.grey.shade200),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          'Expense',
                          style: TextStyle(
                            color: _isExpense ? Colors.white : (isDark ? Colors.white70 : Colors.black87),
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: GestureDetector(
                      onTap: () {
                        setState(() {
                          _isExpense = false;
                          final defaultIncomeCat = categories.firstWhere(
                            (c) => c.isIncome,
                            orElse: () => categories.isNotEmpty ? categories.first : AppConstants.defaultCategories.first,
                          );
                          _selectedCategory = defaultIncomeCat.name;
                        });
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        decoration: BoxDecoration(
                          color: !_isExpense ? const Color(0xFF00B894) : (isDark ? const Color(0xFF28293D) : Colors.grey.shade200),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          'Income',
                          style: TextStyle(
                            color: !_isExpense ? Colors.white : (isDark ? Colors.white70 : Colors.black87),
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),

              // Amount Input
              TextFormField(
                controller: _amountController,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                decoration: InputDecoration(
                  labelText: 'Amount',
                  prefixText: '$currency ',
                  prefixStyle: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
                  filled: true,
                  fillColor: cardBg,
                ),
                validator: (val) {
                  if (val == null || val.trim().isEmpty) return 'Please enter amount';
                  final parsed = double.tryParse(val.trim());
                  if (parsed == null || parsed <= 0) return 'Please enter valid number';
                  return null;
                },
              ),
              const SizedBox(height: 18),

              // Category Selector
              DropdownButtonFormField<String>(
                key: ValueKey('cat_${_isExpense}_$currentCategory'),
                initialValue: currentCategory,
                decoration: InputDecoration(
                  labelText: 'Category',
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
                  filled: true,
                  fillColor: cardBg,
                ),
                items: filteredCategories.map((cat) {
                  return DropdownMenuItem(
                    value: cat.name,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CategoryIconWidget(
                          category: cat,
                          size: 26,
                          iconSize: 13,
                          showTypeBadge: true,
                        ),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Text(cat.name, overflow: TextOverflow.ellipsis),
                        ),
                      ],
                    ),
                  );
                }).toList(),
                onChanged: (val) {
                  if (val != null) setState(() => _selectedCategory = val);
                },
              ),
              const SizedBox(height: 18),

              // Payment Method Selector
              DropdownButtonFormField<String>(
                key: ValueKey('pm_$currentPaymentMethod'),
                initialValue: currentPaymentMethod,
                decoration: InputDecoration(
                  labelText: 'Payment Method',
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
                  filled: true,
                  fillColor: cardBg,
                ),
                items: AppConstants.paymentMethods.map((method) {
                  return DropdownMenuItem(value: method, child: Text(method));
                }).toList(),
                onChanged: (val) {
                  if (val != null) setState(() => _selectedPaymentMethod = val);
                },
              ),
              const SizedBox(height: 18),

              // Specific Credit Card Picker (if Credit Card)
              if (_selectedPaymentMethod == 'Credit Card') ...[
                _buildCreditCardPicker(),
                const SizedBox(height: 18),
              ],

              // Date & Time Picker Tile
              InkWell(
                onTap: _pickDateTime,
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  decoration: BoxDecoration(
                    color: cardBg,
                    border: Border.all(color: isDark ? Colors.white.withValues(alpha: 0.1) : Colors.grey.shade300),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.calendar_today_outlined, size: 20, color: Color(0xFF6C5CE7)),
                      const SizedBox(width: 12),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Date & Time', style: TextStyle(fontSize: 11, color: Colors.grey.shade500)),
                          const SizedBox(height: 2),
                          Text(
                            Formatters.formatShortDateTime(_selectedDate),
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                      const Spacer(),
                      const Icon(Icons.edit_outlined, size: 18, color: Colors.grey),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),

              // Where from? (Merchant / App / Transit / Store)
              TextFormField(
                controller: _descriptionController,
                decoration: InputDecoration(
                  labelText: _isExpense ? 'Where from? (Merchant / App / Transit)' : 'Where from? (Source / Payer)',
                  hintText: _isExpense ? 'e.g. Flipkart, Swiggy, Auto / Bus, Amazon, Uber...' : 'e.g. Employer, Client, Bank, Friend...',
                  prefixIcon: const Icon(Icons.storefront_rounded, color: Color(0xFF6C5CE7), size: 20),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
                  filled: true,
                  fillColor: cardBg,
                ),
              ),
              const SizedBox(height: 8),

              // Quick Category-Relevant Suggestion Chips (Compact Flex Display)
              Builder(
                builder: (context) {
                  final suggestionChips = _getCategorySuggestionChips(currentCategory, _isExpense);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(
                          'Suggestions for $currentCategory:',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: isDark ? Colors.white60 : Colors.grey.shade600,
                          ),
                        ),
                      ),
                      Wrap(
                        spacing: 5,
                        runSpacing: 5,
                        children: suggestionChips.map((source) {
                          final isSel = _descriptionController.text.trim().toLowerCase() == source.toLowerCase();
                          return InkWell(
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(() {
                                _descriptionController.text = source;
                                _selectedCategory = currentCategory;
                              });
                            },
                            borderRadius: BorderRadius.circular(10),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 150),
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                color: isSel
                                    ? const Color(0xFF6C5CE7)
                                    : (isDark ? const Color(0xFF28293D) : Colors.grey.shade100),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: isSel
                                      ? const Color(0xFF6C5CE7)
                                      : (isDark ? Colors.white12 : Colors.grey.shade300),
                                  width: 0.8,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (isSel) ...[
                                    const Icon(Icons.check_rounded, size: 11, color: Colors.white),
                                    const SizedBox(width: 3),
                                  ],
                                  Text(
                                    source,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: isSel ? FontWeight.bold : FontWeight.w500,
                                      color: isSel
                                          ? Colors.white
                                          : (isDark ? Colors.white70 : const Color(0xFF2D3436)),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 14),

              // Notes ("What was it for?") Field
              TextFormField(
                controller: _notesController,
                maxLines: 2,
                decoration: InputDecoration(
                  labelText: 'Notes / What was it for? (Optional)',
                  hintText: 'e.g. Shoes order, dinner with team, daily commute, flat rent...',
                  prefixIcon: const Icon(Icons.edit_note_rounded, color: Color(0xFF6C5CE7), size: 22),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
                  filled: true,
                  fillColor: cardBg,
                  alignLabelWithHint: true,
                ),
              ),
              const SizedBox(height: 24),

              // Save / Update Button
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _saveForm,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _isExpense ? const Color(0xFFFF7675) : const Color(0xFF00B894),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                  child: Text(
                    widget.transactionToEdit != null
                        ? 'Update Transaction'
                        : (_isExpense ? 'Save Expense' : 'Save Income'),
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCreditCardPicker() {
    final rawCards = LocalStorageService.getCreditCards();
    if (rawCards.isEmpty) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: const Color(0xFF6C5CE7).withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFF6C5CE7).withValues(alpha: 0.3)),
        ),
        child: const Row(
          children: [
            Icon(Icons.info_outline_rounded, color: Color(0xFF6C5CE7), size: 18),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                'No credit cards registered. Tap Add Card on home dashboard to track limits.',
                style: TextStyle(fontSize: 11, color: Color(0xFF6C5CE7)),
              ),
            ),
          ],
        ),
      );
    }

    return DropdownButtonFormField<String>(
      initialValue: _selectedCardLast4 ?? rawCards.first['last4'] as String?,
      decoration: InputDecoration(
        labelText: 'Select Credit Card',
        prefixIcon: const Icon(Icons.credit_card_rounded, color: Color(0xFF6C5CE7)),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
      ),
      items: rawCards.map((c) {
        final cardName = c['cardName'] as String? ?? 'Card';
        final last4 = c['last4'] as String? ?? '0000';
        return DropdownMenuItem<String>(
          value: last4,
          child: Text('$cardName (••$last4)'),
        );
      }).toList(),
      onChanged: (val) {
        if (val != null) setState(() => _selectedCardLast4 = val);
      },
    );
  }

  List<String> _getCategorySuggestionChips(String category, bool isExpense) {
    final cat = category.toLowerCase().trim();
    if (isExpense) {
      if (cat.contains('food') || cat.contains('dining') || cat.contains('restaurant') || cat.contains('cafe')) {
        return const [
          'Swiggy', 'Zomato', 'EatSure', 'Faasos', 'Behrouz Biryani', 'Magicpin',
          'Chicken', 'Mutton', 'Veg', 'McDonald\'s', 'Domino\'s', 'KFC',
          'Burger King', 'Pizza Hut', 'Starbucks', 'Subway', 'Local Cafe / Dhaba', 'Bakery'
        ];
      } else if (cat.contains('shop') || cat.contains('cloth') || cat.contains('mall')) {
        return const [
          'Amazon', 'Flipkart', 'Myntra', 'Ajio', 'Meesho', 'Tata Neu', 'Tata CLiQ',
          'Nykaa', 'JioMart', 'Shopsy', 'Zara', 'H&M', 'Croma', 'Reliance Digital',
          'Decathlon', 'Lenskart'
        ];
      } else if (cat.contains('travel') || cat.contains('transport') || cat.contains('commute') || cat.contains('transit')) {
        return const [
          'Uber', 'Ola', 'Rapido', 'Auto / Bus', 'Metro',
          'Flight / IndiGo', 'IRCTC / Train', 'MakeMyTrip', 'RedBus', 'Toll / Fastag'
        ];
      } else if (cat.contains('grocer') || cat.contains('mart') || cat.contains('kirana') || cat.contains('vegetable')) {
        return const [
          'Blinkit', 'Zepto', 'Instamart', 'BigBasket', 'DMart', 'JioMart',
          'Kirana Store', 'Milk / Dairy', 'Nature\'s Basket', 'Country Delight', 'Licious'
        ];
      } else if (cat.contains('fuel') || cat.contains('petrol') || cat.contains('gas') || cat.contains('diesel')) {
        return const [
          'Fuel Station', 'Indian Oil (IOCL)', 'Bharat Petroleum (BPCL)',
          'HPCL', 'Shell Petrol', 'CNG Station'
        ];
      } else if (cat.contains('entertain') || cat.contains('movie') || cat.contains('music') || cat.contains('game')) {
        return const [
          'Netflix', 'Amazon Prime', 'Hotstar', 'BookMyShow', 'Spotify',
          'YouTube Premium', 'PVR / INOX', 'Sony LIV', 'PlayStation / Steam'
        ];
      } else if (cat.contains('bill') || cat.contains('utility') || cat.contains('recharge') || cat.contains('electric') || cat.contains('wifi')) {
        return const [
          'Mobile Recharge', 'Tea', 'Coffee', 'Momo', 'Chicken',
          'Mutton', 'Ice Cream', 'Snacks', 'Chai / Samosa', 'Street Food',
          'Fast Food', 'Juice / Shake', 'Outside Food', 'Cold Drink', 'Dessert'
        ];
      } else if (cat.contains('medic') || cat.contains('health') || cat.contains('doctor') || cat.contains('pharma') || cat.contains('gym')) {
        return const [
          'Apollo Pharmacy', 'PharmEasy', 'Tata 1mg', 'Doctor Clinic',
          'Hospital', 'Cult.fit / Gym', 'Lab Diagnostic', 'Dental Clinic'
        ];
      } else if (cat.contains('educat') || cat.contains('school') || cat.contains('college') || cat.contains('course') || cat.contains('book')) {
        return const [
          'School / College Fee', 'Tuition / Coaching', 'Books / Stationery',
          'Udemy / Coursera', 'Exam Fee', 'Library'
        ];
      } else if (cat.contains('rent') || cat.contains('house') || cat.contains('pg') || cat.contains('flat')) {
        return const [
          'House / Flat Rent', 'PG Rent', 'Room Rent', 'NoBroker', 'Landlord', 'Society Maintenance'
        ];
      } else if (cat.contains('invest') || cat.contains('stock') || cat.contains('mutual') || cat.contains('sip') || cat.contains('crypto')) {
        return const [
          'Zerodha', 'Groww', 'SIP / Mutual Fund', 'Stock Purchase',
          'FD / RD Deposit', 'Angel One', 'Upstox'
        ];
      } else if (cat.contains('lent') || cat.contains('given') || cat.contains('borrow') || cat.contains('loan') || cat.contains('emi') || cat.contains('repay')) {
        return const [
          'Friend Loan', 'Colleague', 'Family Member', 'Borrower', 'Personal Loan EMI', 'Home Loan EMI'
        ];
      } else if (cat.contains('credit card') || cat.contains('cc bill') || cat.contains('card bill')) {
        return const [
          'HDFC Card Bill', 'SBI Card Bill', 'ICICI Card Bill', 'Axis Card Bill',
          'OneCard Bill', 'Amex Bill', 'CRED App'
        ];
      } else {
        return const [
          'Flipkart', 'Swiggy', 'Auto / Bus', 'Amazon', 'Zomato',
          'Blinkit', 'Uber', 'Zepto', 'Metro', 'Netflix', 'Fuel Station'
        ];
      }
    } else {
      if (cat.contains('salary') || cat.contains('wage') || cat.contains('payroll') || cat.contains('stipend')) {
        return const [
          'Company / Employer', 'Monthly Salary', 'Client Payout', 'Stipend', 'Bonus / Appraisal'
        ];
      } else if (cat.contains('invest') || cat.contains('return') || cat.contains('dividend') || cat.contains('interest')) {
        return const [
          'Dividend', 'FD Interest', 'Groww / Zerodha', 'Stock Profit',
          'Mutual Fund Return', 'Bank Savings Interest'
        ];
      } else if (cat.contains('gift') || cat.contains('bonus') || cat.contains('reward')) {
        return const [
          'Festival Bonus', 'Birthday Gift', 'Rewards / Prize', 'Family Gift', 'Company Incentive'
        ];
      } else if (cat.contains('returned') || cat.contains('refund') || cat.contains('reimburse') || cat.contains('repay')) {
        return const [
          'Friend Returned', 'Office Reimbursement', 'Refund (Amazon / Flipkart)',
          'Borrowed Back', 'UPI Refund'
        ];
      } else if (cat.contains('pocket') || cat.contains('allowance')) {
        return const [
          'Parents (Dad / Mom)', 'Monthly Allowance', 'Relative', 'Pocket Money'
        ];
      } else if (cat.contains('payment') && cat.contains('card')) {
        return const [
          'Bank Transfer', 'Auto Debit', 'Bill Payment App', 'CRED', 'Debit Card'
        ];
      } else if (cat.contains('cashback') || cat.contains('points')) {
        return const [
          'HDFC Cashback', 'SBI Cashback', 'Axis Cashback', 'Merchant Refund', 'Card Reward Points'
        ];
      } else {
        return const [
          'Freelance / Client', 'Cashback', 'Bank Interest', 'Friend', 'Consulting / Project', 'Part-time Gig'
        ];
      }
    }
  }
}
