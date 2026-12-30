import 'dart:ui';

const _countriesUsingMiles = {'US', 'GB', 'LR', 'MM'};

/// A distance in the unit used where the phone is set to.
String formatDistance(double km, {Locale? locale}) {
  final country = (locale ?? PlatformDispatcher.instance.locale).countryCode;
  return _countriesUsingMiles.contains(country)
      ? '${(km / 1.609344).toStringAsFixed(1)} mi'
      : '${km.toStringAsFixed(1)} km';
}
