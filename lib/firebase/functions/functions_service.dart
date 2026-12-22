import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_constants.dart';

/// Top-level key of the metadata envelope attached to every callable request.
///
/// The functions unwrap this envelope centrally in `functions/src/appCheck.ts`
/// and compare `clientVersion` with the server-side minimum version. Keeping
/// the app version out of the user's parameter map means the server callable
/// still receives null / the exact original payload.
const String callableEnvelopeKey = '__stayserve';

/// Platform name sent in the callable metadata envelope.
///
/// The backend lower-cases it and can apply a platform-specific minimum
/// version (`MIN_APP_VERSION_ANDROID`, `MIN_APP_VERSION_IOS`, ...).
String callableClientPlatform() {
  if (kIsWeb) return 'web';
  return defaultTargetPlatform.name;
}

final cloudFunctionsProvider = Provider<FirebaseFunctions>(
  (ref) => FirebaseFunctions.instance,
);

final functionsServiceProvider = Provider<FunctionsService>((ref) {
  return FunctionsService(ref.watch(cloudFunctionsProvider));
});

class FunctionsService {
  final FirebaseFunctions _functions;

  FunctionsService(this._functions);

  /// Calls a callable Cloud Function by name.
  ///
  /// Every money-moving operation lives in its own repository (see
  /// `payment_repository.dart`) rather than here, so that the amount, the
  /// payee and the verification state always stay under server control.
  Future<HttpsCallableResult> callFunction(
    String name, {
    Map<String, dynamic>? parameters,
  }) async {
    // Every callable carries the app version and platform in a small
    // envelope. The backend removes it before the callable's own handler
    // runs, so the handler payload is unchanged while a server-side update
    // gate can still reject retired client versions.
    final envelope = <String, dynamic>{
      callableEnvelopeKey: <String, dynamic>{
        'clientVersion': AppConstants.appVersion,
        'platform': callableClientPlatform(),
      },
      'data': parameters,
    };
    final callable = _functions.httpsCallable(name);
    return await callable.call(envelope);
  }

  /// Calls a callable and returns its response as a JSON object.
  ///
  /// Repositories which need response fields use this instead of accepting an
  /// arbitrary payload shape. It also keeps the transport detail out of the
  /// repositories and makes their fail-closed validation directly testable.
  Future<Map<String, dynamic>> callFunctionData(
    String name, {
    Map<String, dynamic>? parameters,
  }) async {
    final result = await callFunction(name, parameters: parameters);
    final data = result.data;
    if (data is! Map) {
      throw StateError('The server returned an invalid response.');
    }
    return Map<String, dynamic>.from(data);
  }

  /// Calls a callable that has no result the caller needs.
  ///
  /// Callable failures are converted into a normal [Exception] carrying the
  /// server's readable message. Screens can therefore show the real reason
  /// (for example "This room still has occupants") instead of the technical
  /// Firebase exception text.
  Future<void> callVoidFunction(
    String name, {
    required Map<String, dynamic> parameters,
    required String fallbackMessage,
  }) async {
    try {
      await callFunction(name, parameters: parameters);
    } on FirebaseFunctionsException catch (error) {
      final message = error.message?.trim();
      throw Exception(
        message == null || message.isEmpty ? fallbackMessage : message,
      );
    }
  }
}
