import 'package:flutter/material.dart';
import '../models/transaction_model.dart';
import '../models/monthly_summary_model.dart';
import '../services/api_service.dart';

enum TransactionLoadState { initial, loading, loaded, error }

class TransactionProvider extends ChangeNotifier {
  List<TransactionModel> _transactions = [];
  TransactionLoadState _state = TransactionLoadState.initial;
  String? _errorMessage;
  String? _selectedSource;
  MonthlySummaryModel? _monthlySummary;

  // Review inbox
  List<TransactionModel> _reviewItems = [];
  Map<String, int> _reviewCounts = {};
  bool _showReviewOnly = false;

  List<TransactionModel> get transactions => _transactions;
  TransactionLoadState get state => _state;
  String? get errorMessage => _errorMessage;
  String? get selectedSource => _selectedSource;
  bool get isLoading => _state == TransactionLoadState.loading;
  bool get hasError => _state == TransactionLoadState.error;
  bool get hasData => _transactions.isNotEmpty;
  int get totalCount => _transactions.length;
  MonthlySummaryModel? get monthlySummary => _monthlySummary;

  List<TransactionModel> get reviewItems => _reviewItems;
  Map<String, int> get reviewCounts => _reviewCounts;
  int get reviewCount => _reviewItems.length;
  bool get showReviewOnly => _showReviewOnly;

  /// What the list shows: the review inbox, or the source-filtered list.
  List<TransactionModel> get visibleTransactions =>
      _showReviewOnly ? _reviewItems : _transactions;

  /// Loads the review inbox. Failure (e.g. migration not applied yet) just
  /// hides the inbox — it never breaks the transaction list.
  Future<void> fetchReviewInbox() async {
    try {
      final data = await ApiService.getReviewInbox();
      final list = (data['transactions'] as List? ?? [])
          .map((t) => TransactionModel.fromJson(t as Map<String, dynamic>))
          .toList();
      _reviewItems = list;
      _reviewCounts = (data['by_reason'] as Map? ?? {})
          .map((k, v) => MapEntry(k.toString(), (v as num).toInt()));
    } catch (_) {
      _reviewItems = [];
      _reviewCounts = {};
    }
    if (_showReviewOnly && _reviewItems.isEmpty) _showReviewOnly = false;
    notifyListeners();
  }

  void setReviewOnly(bool value) {
    if (_showReviewOnly == value) return;
    _showReviewOnly = value;
    notifyListeners();
  }

  /// Confirm / dismiss / correct / remove_duplicate, then refresh both the
  /// list and the inbox so totals stay consistent.
  Future<Map<String, dynamic>> resolveReview(
    TransactionModel transaction,
    String action, {
    String? category,
    String? merchantName,
    bool applyToMerchant = true,
  }) async {
    final result = await ApiService.reviewTransaction(
      transaction.id,
      action,
      category: category,
      merchantName: merchantName,
      applyToMerchant: applyToMerchant,
    );
    _reviewItems.removeWhere((t) => t.id == transaction.id);
    notifyListeners();
    await refresh();
    return result;
  }

  Future<void> fetchMonthlySummary() async {
    try {
      _monthlySummary = await ApiService.getMonthlySummary();
      notifyListeners();
    } catch (_) {
      // Non-critical for the dashboard hero card — fail silently.
    }
  }

  Future<void> fetchTransactions({String? source}) async {
    _state = TransactionLoadState.loading;
    _errorMessage = null;
    notifyListeners();

    try {
      _transactions = await ApiService.getTransactions(source: source);
      _selectedSource = source;
      _state = TransactionLoadState.loaded;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      _state = TransactionLoadState.error;
    } catch (e) {
      _errorMessage = 'Failed to load transactions: $e';
      _state = TransactionLoadState.error;
    }

    notifyListeners();
  }

  Future<void> refresh() async {
    await Future.wait([
      fetchTransactions(source: _selectedSource),
      fetchMonthlySummary(),
      fetchReviewInbox(),
    ]);
  }

  void clearError() {
    _errorMessage = null;
    _state = TransactionLoadState.initial;
    notifyListeners();
  }

  /// Corrects one transaction's category. Updates the row locally right
  /// away, then reloads when other rows of the same merchant changed too.
  Future<void> updateCategory(
    TransactionModel transaction,
    String category, {
    bool applyToMerchant = true,
  }) async {
    final result = await ApiService.updateTransactionCategory(
      transaction.id,
      category,
      applyToMerchant: applyToMerchant,
    );
    final index = _transactions.indexWhere((t) => t.id == transaction.id);
    if (index != -1) {
      _transactions[index] = _transactions[index]
          .copyWith(category: category, categorySource: 'user');
      notifyListeners();
    }
    if ((result['also_updated'] as int? ?? 0) > 0) {
      await refresh();
    } else {
      await fetchMonthlySummary();
    }
  }

  /// Deletes transactions for [source] (or everything if null), then
  /// reloads the current view. Returns the number of rows deleted.
  Future<int> deleteTransactions({String? source}) async {
    final deleted = await ApiService.deleteTransactions(source: source);
    await refresh();
    return deleted;
  }
}
