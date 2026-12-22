/// Whether this is the public browser build.
///
/// That build has no server: the files stay in the visitor's own browser
/// (see `web_cloud.dart`), and there is no share link, login or phone sweep.
/// Set by `scripts/build_site_app.sh`.
library;

/// True only in the public browser build.
const bool siteApp = bool.fromEnvironment('SITE_APP');
