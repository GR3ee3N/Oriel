// Access tokens that expire and are replaced with a refresh token.

/// A new access token and the refresh token for the next renewal.
typedef TokenPair = ({String access, String refresh});

/// A sign-in shared by everything that sends requests with it. Requests that
/// fail together renew it once, and Kodi's media requests get the new token
/// before the next API request goes out.
abstract class RenewableTokens {
  RenewableTokens(this.access, this.refresh);

  String access, refresh;

  /// Sends the current token to Kodi's media requests; null while Kodi
  /// doesn't use this sign-in.
  Future<void> Function()? updateMedia;

  Future<void>? _renewing;
  bool _mediaStale = false;

  /// Stores the current tokens. The old refresh token may already be invalid.
  Future<void> save();

  /// Replaces the tokens through [exchange] after the server refused
  /// [failed]. Does nothing if they were replaced since.
  Future<void> renewWith(String failed, Future<TokenPair> Function() exchange) async {
    final running = _renewing;
    if (running != null) return running;
    if (access != failed) return;
    try {
      await (_renewing = _replace(exchange));
    } finally {
      _renewing = null;
    }
  }

  Future<void> _replace(Future<TokenPair> Function() exchange) async {
    final pair = await exchange();
    access = pair.access;
    refresh = pair.refresh;
    _mediaStale = true;
    await save();
    await _syncMedia();
  }

  /// Wait for this before a request, so it's sent with tokens that are up to date.
  Future<void> ready() => _renewing ?? _syncMedia();

  // A failed update is retried on the next API request, before playback.
  Future<void> _syncMedia() async {
    if (!_mediaStale) return;
    final token = access;
    await updateMedia?.call();
    if (token == access) _mediaStale = false;
  }
}
