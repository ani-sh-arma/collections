import 'package:collections/core/models/enums.dart';

/// Human-readable, sentence-case UI labels for core domain enums.
extension SpaceKindLabelX on SpaceKind {
  String get label => switch (this) {
        SpaceKind.personal => 'Personal',
        SpaceKind.split => 'Split',
        SpaceKind.collection => 'Collection',
        SpaceKind.plan => 'Plan',
      };

  String get pluralLabel => switch (this) {
        SpaceKind.personal => 'Personal',
        SpaceKind.split => 'Splits',
        SpaceKind.collection => 'Collections',
        SpaceKind.plan => 'Plans',
      };

  String get subtitle => switch (this) {
        SpaceKind.personal => 'Daily spending, income, and monthly budgets',
        SpaceKind.split => 'Trips, flatmates, dinners, and smart settlements',
        SpaceKind.collection => 'Chanda, group pools, and inline sheets',
        SpaceKind.plan => 'Event budgets with estimates vs actual spend',
      };

  String get defaultIconKey => switch (this) {
        SpaceKind.personal => 'person',
        SpaceKind.split => 'groups',
        SpaceKind.collection => 'table',
        SpaceKind.plan => 'calendar_today',
      };
}

extension SpaceModuleLabelX on SpaceModule {
  String get label => switch (this) {
        SpaceModule.activity => 'Activity',
        SpaceModule.balances => 'Balances',
        SpaceModule.statements => 'Statements',
        SpaceModule.sheet => 'Sheet',
        SpaceModule.plan => 'Plan',
        SpaceModule.budgets => 'Budgets',
        SpaceModule.insights => 'Insights',
      };

  String get description => switch (this) {
        SpaceModule.activity => 'Log expenses, income, and pool entries',
        SpaceModule.balances =>
          'Who owes whom, simplified settlements & member shares',
        SpaceModule.statements =>
          'Visual per-member expense charts, balance math & shareable reports',
        SpaceModule.sheet =>
          'Chanda & upfront pool collection table (feeds Pool fund)',
        SpaceModule.plan =>
          'Pre-trip/event checklist with estimates vs actual spend',
        SpaceModule.budgets => 'Overall or per-category spending caps',
        SpaceModule.insights => 'Category breakdown & spending trend charts',
      };
}

extension PaymentMethodLabelX on PaymentMethod {
  String get label => switch (this) {
        PaymentMethod.upi => 'UPI',
        PaymentMethod.cash => 'Cash',
        PaymentMethod.card => 'Card',
        PaymentMethod.bank => 'Bank',
        PaymentMethod.other => 'Other',
      };
}

extension SplitModeLabelX on SplitMode {
  String get shortLabel => switch (this) {
        SplitMode.none => 'None',
        SplitMode.equal => 'Equal',
        SplitMode.exact => 'Exact',
        SplitMode.percent => '%',
        SplitMode.shares => 'Shares',
        SplitMode.adjustment => '±',
      };

  String get label => switch (this) {
        SplitMode.none => 'Not split',
        SplitMode.equal => 'Equal',
        SplitMode.exact => 'Exact',
        SplitMode.percent => 'Percent',
        SplitMode.shares => 'Shares',
        SplitMode.adjustment => 'Adjust',
      };
}
