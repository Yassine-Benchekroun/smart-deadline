import 'package:flutter/material.dart';

const catalogIcons = <String, IconData>{
  'car': Icons.directions_car_outlined,
  'home': Icons.home_outlined,
  'school': Icons.school_outlined,
  'documents': Icons.description_outlined,
  'id': Icons.badge_outlined,
  'insurance': Icons.verified_user_outlined,
  'tools': Icons.build_outlined,
  'payments': Icons.payments_outlined,
  'internet': Icons.wifi,
  'water': Icons.water_drop_outlined,
  'electricity': Icons.bolt_outlined,
  'calendar': Icons.event_outlined,
  'other': Icons.folder_outlined,
};

IconData catalogIcon(String? key) => catalogIcons[key] ?? Icons.folder_outlined;
