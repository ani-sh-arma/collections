import 'package:collections/core/models/category.dart';
import 'package:collections/core/models/enums.dart';

/// Persistence contract for expense and income categories.
abstract interface class CategoryRepository {
  /// Watches active categories, optionally filtered by [kind] (matching
  /// [kind] or [CategoryKind.both]), ordered by position then name.
  Stream<List<Category>> watchCategories({CategoryKind? kind});

  /// Fetches an active category by [id], or `null` if missing/deleted.
  Future<Category?> getCategoryById(String id);

  /// Creates [category] and enqueues a sync upsert.
  Future<Category> createCategory(Category category);

  /// Updates [category], bumping sync version and enqueuing a sync upsert.
  Future<Category> updateCategory(Category category);

  /// Soft-deletes a non-system category and enqueues a sync delete.
  Future<void> softDeleteCategory(String categoryId);
}
