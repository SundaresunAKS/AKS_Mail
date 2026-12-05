import 'models.dart';

class RequestPayload {
  RequestPayload({required this.source, required this.requestor, required this.sender});
  final String source;
  final String requestor;
  final String sender;
}

/// Detects forwarding requests. Accepted forms (prefix is configurable,
/// matching is case-insensitive and whitespace-tolerant):
///
///     Hi Sundar, please forward emails from billing@vendor.com to colleague@example.com
///     Hi Sundar, please forward emails from billing@vendor.com      (no "to": the sender)
///     Hi Sundar, billing@vendor.com                                 (the sender)
///     Hi Sundar, please forward emails from @vendor.com to me@x.com (whole domain)
///
/// The body is searched first (quoted `>` lines ignored), then the subject.
class RequestParser {
  RequestParser(String commandPrefix) {
    final prefix = commandPrefix.trim().split(RegExp(r'\s+')).map(RegExp.escape).join(r'\s+');
    _full = RegExp(
      '$prefix$_sep(?:(?:kindly|please|pls)\\s+)?(?:auto[- ]?)?forward\\s+'
      '(?:(?:all|any|the)\\s+)?(?:(?:e-?mails?|mails?|messages?)\\s+)?from\\s+<?($_source)>?/?'
      '(?:\\s+to\\s+<?($_email)>?)?',
      caseSensitive: false,
    );
    _short = RegExp('$prefix$_sep<?($_source)>?(?![A-Za-z0-9.@-])', caseSensitive: false);
  }

  static const _email = r"[A-Za-z0-9._%+'-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}";
  static const _domain = r'@?(?:[A-Za-z0-9-]+\.)+[A-Za-z]{2,}';
  static const _source = '(?:$_email|$_domain)';
  static const _sep = r'\s*[,:;!\-–—]?\s*';

  late final RegExp _full;
  late final RegExp _short;

  /// Mail programs turn a typed address into a link and write the link target
  /// into the plain text, before or after the visible text:
  ///
  ///     from <http://mail.vendor.com/> mail.vendor.com        (Outlook)
  ///     from a@vendor.com<mailto:a@vendor.com> to b@x.com<mailto:b@x.com>
  ///
  /// These wrappers are dropped so that only what the person typed is read.
  static final _wrappedLink = RegExp(r'<\s*(?:https?://|mailto:)[^>\s]*>', caseSensitive: false);
  static final _linkScheme = RegExp(r'(?:https?://|mailto:)', caseSensitive: false);

  static String _clean(String text) => text
      .split('\n')
      .where((l) => !l.trimLeft().startsWith('>'))
      .join(' ')
      .replaceAll(_wrappedLink, ' ')
      .replaceAll(_linkScheme, '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  /// "www.vendor.com" and "vendor.com/" both mean the domain vendor.com.
  static String _tidySource(String source) {
    var s = source.toLowerCase();
    if (!s.contains('@') || s.startsWith('@')) {
      final at = s.startsWith('@');
      var host = at ? s.substring(1) : s;
      if (host.startsWith('www.')) host = host.substring(4);
      s = at ? '@$host' : host;
    }
    return s;
  }

  RequestPayload? parse({required String sender, required String subject, required String body}) {
    final from = sender.trim().toLowerCase();
    for (final text in [_clean(body), _clean(subject)]) {
      String? source, requestor;
      final full = _full.firstMatch(text);
      if (full != null) {
        source = full.group(1);
        requestor = full.group(2) ?? from; // no "to <address>" -> the sender
      } else {
        final short = _short.firstMatch(text);
        if (short != null) {
          source = short.group(1);
          requestor = from;
        }
      }
      if (source == null || requestor == null) continue;
      source = _tidySource(source);
      requestor = requestor.toLowerCase();
      if (!isValidEmail(requestor)) continue;
      if (source == requestor || source.replaceFirst('@', '') == requestor) continue;
      return RequestPayload(source: source, requestor: requestor, sender: from);
    }
    return null;
  }
}
