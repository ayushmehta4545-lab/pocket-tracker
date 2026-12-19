class BudgetModel {
  final String id;
  final String uid;
  final String category;
  final double monthlyLimit;
  final double? allocationPercentage;

  BudgetModel({
    required this.id,
    required this.uid,
    required this.category,
    required this.monthlyLimit,
    this.allocationPercentage,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'uid': uid,
      'category': category,
      'monthlyLimit': monthlyLimit,
      if (allocationPercentage != null) 'allocationPercentage': allocationPercentage,
    };
  }

  factory BudgetModel.fromMap(Map<dynamic, dynamic> map) {
    return BudgetModel(
      id: map['id'] ?? '',
      uid: map['uid'] ?? 'local_user',
      category: map['category'] ?? '',
      monthlyLimit: (map['monthlyLimit'] as num).toDouble(),
      allocationPercentage: map['allocationPercentage'] != null
          ? (map['allocationPercentage'] as num).toDouble()
          : null,
    );
  }
}
