import 'package:collections/core/sync/sync_types.dart';
import 'package:equatable/equatable.dart';

import 'enums.dart';
import 'model_helpers.dart';

class TransactionPayment extends Equatable {
  final String id;
  final String transactionId;
  final String personId;
  final int amountMinor;
  final SyncMetadata sync;

  const TransactionPayment({
    required this.id,
    required this.transactionId,
    required this.personId,
    required this.amountMinor,
    required this.sync,
  });

  TransactionPayment copyWith({
    String? id,
    String? transactionId,
    String? personId,
    int? amountMinor,
    SyncMetadata? sync,
  }) {
    return TransactionPayment(
      id: id ?? this.id,
      transactionId: transactionId ?? this.transactionId,
      personId: personId ?? this.personId,
      amountMinor: amountMinor ?? this.amountMinor,
      sync: sync ?? this.sync,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'id': id,
      'transactionId': transactionId,
      'personId': personId,
      'amountMinor': amountMinor,
      ...sync.toJson(),
    };
  }

  factory TransactionPayment.fromJson(Map<String, Object?> json) {
    return TransactionPayment(
      id: jsonString(json, 'id'),
      transactionId: jsonString(json, 'transactionId'),
      personId: jsonString(json, 'personId'),
      amountMinor: jsonInt(json, 'amountMinor'),
      sync: SyncMetadata.fromJson(json),
    );
  }

  @override
  List<Object?> get props => [id, transactionId, personId, amountMinor, sync];
}

class TransactionSplit extends Equatable {
  final String id;
  final String transactionId;
  final String personId;
  final int shareMinor;
  final int? inputValue;
  final SyncMetadata sync;

  const TransactionSplit({
    required this.id,
    required this.transactionId,
    required this.personId,
    required this.shareMinor,
    this.inputValue,
    required this.sync,
  });

  TransactionSplit copyWith({
    String? id,
    String? transactionId,
    String? personId,
    int? shareMinor,
    Object? inputValue = modelUnset,
    SyncMetadata? sync,
  }) {
    return TransactionSplit(
      id: id ?? this.id,
      transactionId: transactionId ?? this.transactionId,
      personId: personId ?? this.personId,
      shareMinor: shareMinor ?? this.shareMinor,
      inputValue: resolveNullable<int>(inputValue, this.inputValue),
      sync: sync ?? this.sync,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'id': id,
      'transactionId': transactionId,
      'personId': personId,
      'shareMinor': shareMinor,
      'inputValue': inputValue,
      ...sync.toJson(),
    };
  }

  factory TransactionSplit.fromJson(Map<String, Object?> json) {
    return TransactionSplit(
      id: jsonString(json, 'id'),
      transactionId: jsonString(json, 'transactionId'),
      personId: jsonString(json, 'personId'),
      shareMinor: jsonInt(json, 'shareMinor'),
      inputValue: jsonNullableInt(json, 'inputValue'),
      sync: SyncMetadata.fromJson(json),
    );
  }

  @override
  List<Object?> get props => [
    id,
    transactionId,
    personId,
    shareMinor,
    inputValue,
    sync,
  ];
}

class LedgerTransaction extends Equatable {
  final String id;
  final String spaceId;
  final String title;
  final String? note;
  final TransactionType type;
  final int amountMinor;
  final String currencyCode;
  final PaymentMethod paymentMethod;
  final SplitMode splitMode;
  final String? categoryId;
  final String? planItemId;
  final int occurredAtMs;
  final SyncMetadata sync;

  const LedgerTransaction({
    required this.id,
    required this.spaceId,
    required this.title,
    this.note,
    this.type = TransactionType.expense,
    required this.amountMinor,
    this.currencyCode = 'INR',
    this.paymentMethod = PaymentMethod.upi,
    required this.splitMode,
    this.categoryId,
    this.planItemId,
    required this.occurredAtMs,
    required this.sync,
  });

  LedgerTransaction copyWith({
    String? id,
    String? spaceId,
    String? title,
    Object? note = modelUnset,
    TransactionType? type,
    int? amountMinor,
    String? currencyCode,
    PaymentMethod? paymentMethod,
    SplitMode? splitMode,
    Object? categoryId = modelUnset,
    Object? planItemId = modelUnset,
    int? occurredAtMs,
    SyncMetadata? sync,
  }) {
    return LedgerTransaction(
      id: id ?? this.id,
      spaceId: spaceId ?? this.spaceId,
      title: title ?? this.title,
      note: resolveNullable<String>(note, this.note),
      type: type ?? this.type,
      amountMinor: amountMinor ?? this.amountMinor,
      currencyCode: currencyCode ?? this.currencyCode,
      paymentMethod: paymentMethod ?? this.paymentMethod,
      splitMode: splitMode ?? this.splitMode,
      categoryId: resolveNullable<String>(categoryId, this.categoryId),
      planItemId: resolveNullable<String>(planItemId, this.planItemId),
      occurredAtMs: occurredAtMs ?? this.occurredAtMs,
      sync: sync ?? this.sync,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'id': id,
      'spaceId': spaceId,
      'title': title,
      'note': note,
      'type': type.name,
      'amountMinor': amountMinor,
      'currencyCode': currencyCode,
      'paymentMethod': paymentMethod.name,
      'splitMode': splitMode.name,
      'categoryId': categoryId,
      'planItemId': planItemId,
      'occurredAtMs': occurredAtMs,
      ...sync.toJson(),
    };
  }

  factory LedgerTransaction.fromJson(Map<String, Object?> json) {
    final rawCurrency = jsonString(json, 'currencyCode', 'INR').trim();
    return LedgerTransaction(
      id: jsonString(json, 'id'),
      spaceId: jsonString(json, 'spaceId'),
      title: jsonString(json, 'title'),
      note: jsonNullableString(json, 'note'),
      type: enumFromName(
        TransactionType.values,
        json['type'],
        TransactionType.expense,
      ),
      amountMinor: jsonInt(json, 'amountMinor'),
      currencyCode: rawCurrency.isEmpty ? 'INR' : rawCurrency,
      paymentMethod: enumFromName(
        PaymentMethod.values,
        json['paymentMethod'],
        PaymentMethod.upi,
      ),
      splitMode: SplitMode.fromName(
        jsonNullableString(json, 'splitMode'),
        fallback: SplitMode.none,
      ),
      categoryId: jsonNullableString(json, 'categoryId'),
      planItemId: jsonNullableString(json, 'planItemId'),
      occurredAtMs: jsonInt(json, 'occurredAtMs'),
      sync: SyncMetadata.fromJson(json),
    );
  }

  @override
  List<Object?> get props => [
    id,
    spaceId,
    title,
    note,
    type,
    amountMinor,
    currencyCode,
    paymentMethod,
    splitMode,
    categoryId,
    planItemId,
    occurredAtMs,
    sync,
  ];
}

class TransactionWithDetails extends Equatable {
  final LedgerTransaction transaction;
  final List<TransactionPayment> payments;
  final List<TransactionSplit> splits;

  const TransactionWithDetails({
    required this.transaction,
    this.payments = const [],
    this.splits = const [],
  });

  TransactionWithDetails copyWith({
    LedgerTransaction? transaction,
    List<TransactionPayment>? payments,
    List<TransactionSplit>? splits,
  }) {
    return TransactionWithDetails(
      transaction: transaction ?? this.transaction,
      payments: payments ?? this.payments,
      splits: splits ?? this.splits,
    );
  }

  @override
  List<Object?> get props => [transaction, payments, splits];
}
