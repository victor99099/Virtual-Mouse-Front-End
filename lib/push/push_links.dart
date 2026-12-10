enum PushLinkKind { home, support, connect, web }

class PushLink {
  const PushLink(this.kind, [this.uri]);

  final PushLinkKind kind;
  final Uri? uri;
}

bool _ownHost(String host) =>
    host == 'deebugs.com' || host.endsWith('.deebugs.com');

String _trimSlash(String raw) =>
    raw.length > 1 && raw.endsWith('/') ? raw.substring(0, raw.length - 1) : raw;

PushLink parsePushLink(String link) {
  final raw = link.trim();
  final path = _trimSlash(raw);
  if (path == '/support' || path == 'support') {
    return const PushLink(PushLinkKind.support);
  }
  if (path == '/connect' || path == 'connect') {
    return const PushLink(PushLinkKind.connect);
  }
  final uri = Uri.tryParse(raw);
  if (uri != null && uri.scheme == 'https' && _ownHost(uri.host)) {
    return PushLink(PushLinkKind.web, uri);
  }
  return const PushLink(PushLinkKind.home);
}
