import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/core_providers.dart';

void meusicHaptic(WidgetRef ref, {bool selection = false}) {
  if (!ref.read(settingsProvider).hapticsEnabled) return;
  unawaited(
    selection ? HapticFeedback.selectionClick() : HapticFeedback.lightImpact(),
  );
}
