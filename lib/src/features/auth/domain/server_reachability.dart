enum ServerReachabilityStatus { checking, online, offline }

class ServerReachabilityState {
  const new({
    required this.status,
    this.lastCheckedAt,
    this.lastOnlineAt,
    this.lastErrorMessage,
    this.consecutiveFailureCount = 0,
  });

  final ServerReachabilityStatus status;
  final DateTime? lastCheckedAt;
  final DateTime? lastOnlineAt;
  final String? lastErrorMessage;
  final int consecutiveFailureCount;

  ServerReachabilityState copyWith({
    ServerReachabilityStatus? status,
    DateTime? lastCheckedAt,
    DateTime? lastOnlineAt,
    String? lastErrorMessage,
    int? consecutiveFailureCount,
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
    );
  }
}
