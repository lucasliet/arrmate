import '../../../../domain/models/models.dart';

/// Title of [item] with its year, when known.
String importItemTitle(JellyfinItem item) {
  final name = item.name ?? item.id;
  final year = item.productionYear;
  return year == null ? name : '$name ($year)';
}
