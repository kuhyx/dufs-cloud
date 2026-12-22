/// Only the public browser build boots this way.
library;

import 'package:flutter/widgets.dart';

/// Unreachable off the web.
Future<Widget> buildSiteHome() =>
    throw UnsupportedError('the site build is browser-only');
