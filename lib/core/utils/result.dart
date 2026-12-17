sealed class MeusicFailure implements Exception {
  const MeusicFailure(this.message);
  final String message;

  @override
  String toString() => '$runtimeType: $message';
}

final class OfflineFailure extends MeusicFailure {
  const OfflineFailure([super.message = 'No network connection.']);
}

final class UnavailableFailure extends MeusicFailure {
  const UnavailableFailure([super.message = 'This item is unavailable.']);
}

final class ExpiredLeaseFailure extends MeusicFailure {
  const ExpiredLeaseFailure([super.message = 'The stream lease has expired.']);
}

final class RateLimitedFailure extends MeusicFailure {
  const RateLimitedFailure({
    this.retryAfter,
    String message = 'Too many requests.',
  }) : super(message);
  final Duration? retryAfter;
}

final class NetworkFailure extends MeusicFailure {
  const NetworkFailure(super.message, {this.statusCode});
  final int? statusCode;
}

final class ParseFailure extends MeusicFailure {
  const ParseFailure(super.message);
}

final class PermissionFailure extends MeusicFailure {
  const PermissionFailure(super.message);
}

final class AuthRequiredFailure extends MeusicFailure {
  const AuthRequiredFailure([
    super.message = 'Sign in with Google to continue.',
  ]);
}

final class GoogleSignInConfigFailure extends MeusicFailure {
  const GoogleSignInConfigFailure(super.message);
}

sealed class Result<T> {
  const Result();
  const factory Result.success(T value) = Success<T>;
  const factory Result.failure(MeusicFailure failure) = Failure<T>;

  R fold<R>(R Function(T) success, R Function(MeusicFailure) failure) =>
      switch (this) {
        Success<T>(:final value) => success(value),
        Failure<T>(failure: final error) => failure(error),
      };
}

final class Success<T> extends Result<T> {
  const Success(this.value);
  final T value;
}

final class Failure<T> extends Result<T> {
  const Failure(this.failure);
  final MeusicFailure failure;
}
