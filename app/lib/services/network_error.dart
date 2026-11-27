import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Whether [error] means the server could not be reached at all (no route,
/// DNS, refused, reset, timeout), as opposed to the server answering "no".
/// Only these are worth retrying later without asking the user.
bool isNetworkError(Object error) =>
    error is http.ClientException ||
    error is SocketException ||
    error is TimeoutException ||
    error is HttpException ||
    error is TlsException;
