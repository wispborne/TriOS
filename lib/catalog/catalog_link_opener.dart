import 'package:trios/catalog/models/mod_repo_entry.dart';

/// Opens [url] in the Catalog page's built-in browser panel, on behalf of
/// [mod]. A download started from [mod]'s own page is named after it.
///
/// Returns true when the panel shows the page. Returns false when the built-in
/// browser can't run here and the link went to the web browser instead.
typedef CatalogLinkOpener = bool Function(String url, ModRepoEntry mod);
