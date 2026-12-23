export 'package:collections/core/domain/split_engine.dart' show SplitMode;

/// Parses an enum by `.name` with a safe [fallback] for unknown or null values.
T enumFromName<T extends Enum>(Iterable<T> values, Object? raw, T fallback) {
  if (raw is! String || raw.isEmpty) return fallback;
  for (final value in values) {
    if (value.name == raw) return value;
  }
  return fallback;
}

enum SpaceModule {
  activity,
  balances,
  statements,
  sheet,
  plan,
  budgets,
  insights,
}

enum SpaceKind {
  personal,
  split,
  collection,
  plan;

  Set<SpaceModule> get defaultModules => switch (this) {
    SpaceKind.personal => {
      SpaceModule.activity,
      SpaceModule.budgets,
      SpaceModule.insights,
    },
    SpaceKind.split => {
      SpaceModule.activity,
      SpaceModule.balances,
      SpaceModule.statements,
    },
    SpaceKind.collection => {SpaceModule.sheet},
    SpaceKind.plan => {
      SpaceModule.plan,
      SpaceModule.activity,
      SpaceModule.statements,
    },
  };
}

enum MemberRole { owner, member }

enum CategoryKind { expense, income, both }

enum TransactionType { expense, income, poolIn, poolOut, iou }

enum PaymentMethod { upi, cash, card, bank, other }

enum PlanItemStatus { planned, booked, paid, cancelled }

enum BudgetPeriod { monthly, total }

enum SheetColumnType { serial, text, number, currency, boolean, date, select }

enum RowPaymentStatus { unpaid, partial, paid }

/// Encodes enabled [SpaceModule] values as sorted comma-separated `.name`s.
String encodeModules(Set<SpaceModule> modules) {
  final names = modules.map((m) => m.name).toList()..sort();
  return names.join(',');
}

/// Decodes comma-separated [SpaceModule] names, ignoring unknown entries.
Set<SpaceModule> decodeModules(String raw) {
  if (raw.trim().isEmpty) return <SpaceModule>{};
  final result = <SpaceModule>{};
  for (final part in raw.split(',')) {
    final trimmed = part.trim();
    if (trimmed.isEmpty) continue;
    for (final module in SpaceModule.values) {
      if (module.name == trimmed) {
        result.add(module);
        break;
      }
    }
  }
  return result;
}
