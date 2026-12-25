import 'dart:io';

import 'package:flutter/widgets.dart';

final bool isDesktop = Platform.isWindows || Platform.isMacOS || Platform.isLinux;

/// Enough room for the film and a full side panel next to each other.
bool isWide(BuildContext context) => MediaQuery.sizeOf(context).width >= 900;
