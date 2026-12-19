class AuthUser {
  const AuthUser({
    required this.id,
    required this.email,
    required this.sessionVersion,
  });

  final String id;
  final String email;
  final int sessionVersion;

  factory AuthUser.fromJson(Map<String, dynamic> j) {
    return AuthUser(
      id: '${j['id'] ?? ''}',
      email: '${j['email'] ?? ''}',
      sessionVersion: (j['sessionVersion'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'email': email,
        'sessionVersion': sessionVersion,
      };
}

class AuthLoginResult {
  const AuthLoginResult({required this.user, required this.token});

  final AuthUser user;
  final String token;
}
