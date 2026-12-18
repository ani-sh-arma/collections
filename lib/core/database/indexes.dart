import 'package:drift/drift.dart';

/// Creates secondary, soft-delete, and partial unique indexes for schema v2.
Future<void> createDatabaseIndexes(GeneratedDatabase db) async {
  const statements = <String>[
    // Foreign key and query indexes
    'CREATE INDEX IF NOT EXISTS idx_space_members_space_id ON space_members(space_id);',
    'CREATE INDEX IF NOT EXISTS idx_space_members_person_id ON space_members(person_id);',
    'CREATE INDEX IF NOT EXISTS idx_transactions_space_occurred ON transactions(space_id, occurred_at);',
    'CREATE INDEX IF NOT EXISTS idx_transactions_category_id ON transactions(category_id);',
    'CREATE INDEX IF NOT EXISTS idx_transactions_plan_item_id ON transactions(plan_item_id);',
    'CREATE INDEX IF NOT EXISTS idx_transaction_payments_tx_id ON transaction_payments(transaction_id);',
    'CREATE INDEX IF NOT EXISTS idx_transaction_payments_person_id ON transaction_payments(person_id);',
    'CREATE INDEX IF NOT EXISTS idx_transaction_splits_tx_id ON transaction_splits(transaction_id);',
    'CREATE INDEX IF NOT EXISTS idx_transaction_splits_person_id ON transaction_splits(person_id);',
    'CREATE INDEX IF NOT EXISTS idx_settlements_space_id ON settlements(space_id);',
    'CREATE INDEX IF NOT EXISTS idx_settlements_from_person_id ON settlements(from_person_id);',
    'CREATE INDEX IF NOT EXISTS idx_settlements_to_person_id ON settlements(to_person_id);',
    'CREATE INDEX IF NOT EXISTS idx_plan_items_space_position ON plan_items(space_id, position);',
    'CREATE INDEX IF NOT EXISTS idx_budgets_space_id ON budgets(space_id);',
    'CREATE INDEX IF NOT EXISTS idx_sheet_columns_space_position ON sheet_columns(space_id, position);',
    'CREATE INDEX IF NOT EXISTS idx_sheet_rows_space_position ON sheet_rows(space_id, position);',
    'CREATE INDEX IF NOT EXISTS idx_sheet_cells_row_id ON sheet_cells(row_id);',
    'CREATE INDEX IF NOT EXISTS idx_sheet_cells_column_id ON sheet_cells(column_id);',
    'CREATE INDEX IF NOT EXISTS idx_sync_outbox_created_at ON sync_outbox(created_at);',

    // Partial unique indexes enforcing single active self person and default personal space
    'CREATE UNIQUE INDEX IF NOT EXISTS idx_people_single_self ON people(is_self) WHERE is_self = 1 AND deleted_at IS NULL;',
    'CREATE UNIQUE INDEX IF NOT EXISTS idx_spaces_single_default_personal ON spaces(is_default_personal) WHERE is_default_personal = 1 AND deleted_at IS NULL;',

    // Soft-delete indexes
    'CREATE INDEX IF NOT EXISTS idx_spaces_deleted_at ON spaces(deleted_at);',
    'CREATE INDEX IF NOT EXISTS idx_transactions_deleted_at ON transactions(deleted_at);',
    'CREATE INDEX IF NOT EXISTS idx_settlements_deleted_at ON settlements(deleted_at);',
    'CREATE INDEX IF NOT EXISTS idx_plan_items_deleted_at ON plan_items(deleted_at);',
  ];

  for (final sql in statements) {
    await db.customStatement(sql);
  }
}
