// Signing in to a server's account, choosing a profile and connecting to a
// server it can use. Each server kind's adapter implements Account.

import 'dart:async';

import 'provider.dart' show Provider;

/// The kind of media server a backend connects to, as the interface's
/// sentences name it. Each backend describes its own.
class ServerKind {
  const ServerKind(this.name, {this.online = false, this.port});
  final String name;

  /// People sign in to an online service that lists their servers, so messages
  /// name the service; without one they say "the server".
  final bool online;

  /// The usual port, for the example address where one is typed in.
  final int? port;
}

/// A code the user enters on another device to sign in.
class SignInCode {
  const SignInCode({required this.code, required this.title, required this.hint});

  /// Empty when the server takes no codes, leaving only the password.
  final String code;

  /// The sign-in screen's heading.
  final String title;

  /// Where to enter the code, as a sentence.
  final String hint;
}

/// A person who watches with their own progress and settings.
class Profile {
  const Profile({required this.id, required this.name, this.photo, this.protected = false});
  final String id;
  final String name;
  final String? photo;

  /// Switching to it asks for a PIN; signing in as it asks for a password.
  final bool protected;
}

/// A server that answered discovery on the box's network.
class FoundServer {
  const FoundServer({required this.id, required this.name, required this.addresses});
  final String id;
  final String name;

  /// Addresses to try in order.
  final List<String> addresses;
}

class ServerChoice {
  const ServerChoice({required this.id, required this.name, this.owner});
  final String id;
  final String name;

  /// Owner name for a server someone else shares.
  final String? owner;
}

/// Lets a caller stop a running sign-in.
class Cancel {
  final _done = Completer<void>();
  final _waiters = <void Function()>{};
  bool get cancelled => _done.isCompleted;

  /// Completes once cancelled.
  Future<void> get whenCancelled => _done.future;
  void cancel() {
    if (_done.isCompleted) return;
    _done.complete();
    for (final f in List.of(_waiters)) {
      f();
    }
    _waiters.clear();
  }

  /// Wait [d], or less when cancelled.
  Future<void> wait(Duration d) {
    if (cancelled) return Future.value();
    final done = Completer<void>();
    late final Timer timer;
    void stop() {
      timer.cancel();
      _waiters.remove(stop);
      if (!done.isCompleted) done.complete();
    }

    _waiters.add(stop);
    timer = Timer(d, stop);
    return done.future;
  }
}

/// For accounts that can connect directly to a server named by address.
abstract interface class AddressStep {
  /// Whether a server is saved.
  bool known();

  /// Whether sign-in can also start with an online account without naming a
  /// server first.
  bool get optional;

  /// Forget the saved direct server so sign-in returns to the online account.
  Future<void> clear();

  /// Check that [text] reaches a server and keep it; throws a sentence when
  /// it doesn't.
  Future<void> set(String text);

  /// Keep a server found on the network, at the first of its addresses that
  /// answers as that server; throws a sentence when none does.
  Future<void> choose(FoundServer server);

  /// Search the box's network once, giving each server as it answers.
  Stream<FoundServer> find();
}

/// For accounts that also sign in with a user name and password.
abstract interface class PasswordStep {
  /// Users the server lists for its sign-in screen; servers can hide them.
  Future<List<Profile>> users();

  /// Sign in and add the profile; a wrong name or password throws ServerError 401.
  Future<void> signIn(String name, String password);
}

/// For accounts whose profiles live on each server, so a server is reached
/// before listing or picking its profiles.
abstract interface class ServerProfilesStep {
  /// Find an address where server [id] answers; throws [Unreachable] when none
  /// does. Several servers can be tried at once, so this leaves the selected
  /// server alone.
  Future<void> reach(String id);

  /// Make `profiles()`, `useAccount()`, `resume()` and `pick()` act on server
  /// [id], which [reach] found.
  void select(String id);

  /// Restore the server backing the active provider when the user backs out of
  /// picking a profile on another server.
  void revert();
}

abstract interface class Account {
  /// The server's address, for accounts that live on one server.
  AddressStep? get address;

  /// Sign-in by name and password beside the code.
  PasswordStep? get password;

  /// Server selection before profile selection, for accounts whose profiles
  /// live on each server.
  ServerProfilesStep? get serverProfiles;

  /// [signIn] adds a profile beside the saved ones, so the picker offers it.
  bool get addsProfiles;

  /// Whether the saved sign-in still holds.
  Future<bool> restore();

  /// Show codes until the user enters one, renewing expired codes; completes
  /// once signed in.
  Future<void> signIn(void Function(SignInCode code) show, Cancel cancel);

  /// Forget the sign-in and its profile.
  Future<void> signOut();

  /// Profiles to choose or unlock. An empty list uses the account directly.
  Future<List<Profile>> profiles();

  /// The profile last picked, for the picker's focus.
  String? lastProfile();

  /// Use the account's own profile, for accounts with nothing to pick.
  Future<Profile> useAccount();

  /// The last profile, when it can be used without asking: within the same
  /// run of the add-on, or always with [auto].
  Future<Profile?> resume(bool auto);

  /// Switch to [profile]; a wrong PIN throws ServerError 401 or 403.
  Future<Profile> pick(Profile profile, [String? pin]);

  /// Servers the current profile can use, in the account service's order;
  /// a server without an owner is the account's own.
  Future<List<ServerChoice>> servers();

  /// The server last chosen by the current profile.
  String? savedServer();
  Future<void> saveServer(String id);

  /// Connect the current profile to a server; throws Unreachable when none
  /// of its addresses answer.
  Future<Provider> connect(String id);

  /// Release resources held by this account, such as its HTTP client.
  void dispose();
}
