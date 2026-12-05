// Failures the session tells apart, whichever server they come from.

/// A server answered with an HTTP error status.
class ServerError implements Exception {
  const ServerError(this.status, this.message);
  final int status;
  final String message;

  @override
  String toString() => message;
}

/// None of a server's addresses answered.
class Unreachable implements Exception {
  const Unreachable(this.message);
  final String message;

  @override
  String toString() => message;
}

/// The box couldn't reach the service at all.
class Offline implements Exception {
  const Offline(this.message);
  final String message;

  @override
  String toString() => message;
}

/// A failure whose [message] is already formatted for the user.
class SessionMessage implements Exception {
  const SessionMessage(this.message);
  final String message;

  @override
  String toString() => message;
}
