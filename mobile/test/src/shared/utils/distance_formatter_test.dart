import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:soundcheck_flutter/src/shared/utils/distance_formatter.dart';

void main() {
  test('uses miles where people do, and kilometres elsewhere', () {
    expect(formatDistance(10, locale: const Locale('en', 'US')), '6.2 mi');
    expect(formatDistance(10, locale: const Locale('de', 'DE')), '10.0 km');
    expect(formatDistance(10, locale: const Locale('en')), '10.0 km');
  });
}
