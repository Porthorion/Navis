enum ServerReachabilityStatus { checking, online, offline }

class ServerReachabilityState {
  const new({
    required this.status,
    this.lastCheckedAt,
    this.lastOnlineAt,
    this.lastErrorMessage,
    this.consecutiveFailureCount = 0,
    this.passwordRefused = false,
  });

  final ServerReachabilityStatus status;
  final DateTime? lastCheckedAt;
  final DateTime? lastOnlineAt;
  final String? lastErrorMessage;
  final int consecutiveFailureCount;

  /// The last failed check was the server refusing the password (error 40).
  /// Cleared with the error message.
  final bool passwordRefused;

  ServerReachabilityState copyWith({
    ServerReachabilityStatus? status,
    DateTime? lastCheckedAt,
    DateTime? lastOnlineAt,
    String? lastErrorMessage,
    int? consecutiveFailureCount,
    bool? passwordRefused,
    bool clearErrorMessage = false,
  }) {
    return ServerReachabilityState(
      status: status ?? this.status,
      lastCheckedAt: lastCheckedAt ?? this.lastCheckedAt,
      lastOnlineAt: lastOnlineAt ?? this.lastOnlineAt,
      lastErrorMessage: clearErrorMessage
          ? null
          : lastErrorMessage ?? this.lastErrorMessage,
      consecutiveFailureCount:
          consecutiveFailureCount ?? this.consecutiveFailureCount,
      passwordRefused:
          !clearErrorMessage && (passwordRefused ?? this.passwordRefused),
    );
  }
}
