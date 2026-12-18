import 'package:flutter/material.dart';

/// Maps persisted icon keys to clean Material rounded icons.
class AppIcons {
  const AppIcons._();

  /// Curated icon keys offered in the Create Space picker.
  static const List<String> spaceIconKeys = [
    'wallet',
    'home',
    'groups',
    'flight',
    'celebration',
    'shopping_cart',
    'savings',
    'work',
    'restaurant',
    'directions_car',
    'calendar_today',
    'table',
  ];

  static const Map<String, IconData> _icons = {
    // Seed & migration keys.
    'restaurant': Icons.restaurant_rounded,
    'flight': Icons.flight_rounded,
    'hotel': Icons.hotel_rounded,
    'shopping_basket': Icons.shopping_basket_rounded,
    'receipt_long': Icons.receipt_long_rounded,
    'shopping_bag': Icons.shopping_bag_rounded,
    'movie': Icons.movie_rounded,
    'favorite': Icons.favorite_rounded,
    'directions_car': Icons.directions_car_rounded,
    'autorenew': Icons.autorenew_rounded,
    'celebration': Icons.celebration_rounded,
    'payments': Icons.payments_rounded,
    'card_giftcard': Icons.card_giftcard_rounded,
    'category': Icons.category_rounded,
    'person': Icons.person_rounded,
    'table': Icons.table_chart_rounded,
    'folder': Icons.folder_rounded,
    // Common space keys.
    'wallet': Icons.account_balance_wallet_rounded,
    'home': Icons.home_rounded,
    'groups': Icons.groups_rounded,
    'calendar_today': Icons.calendar_today_rounded,
    'shopping_cart': Icons.shopping_cart_rounded,
    'savings': Icons.savings_rounded,
    'work': Icons.work_rounded,
    'school': Icons.school_rounded,
    'local_cafe': Icons.local_cafe_rounded,
    'sports_esports': Icons.sports_esports_rounded,
    'medical_services': Icons.medical_services_rounded,
    'pets': Icons.pets_rounded,
  };

  /// Returns the rounded [IconData] for [key], falling back to
  /// [Icons.folder_outlined] when unrecognized or null.
  static IconData forKey(String? key) {
    if (key == null) return Icons.folder_outlined;
    return _icons[key.trim().toLowerCase()] ?? Icons.folder_outlined;
  }
}
