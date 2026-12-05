// The driver of the integration test.
//
// It is the standard entry point of `flutter drive`:
//
//   flutter drive \
//     --driver=test_driver/integration_test.dart \
//     --target=integration_test/app_walkthrough_test.dart
//
// The report of the run is written into `integration_response_data.json`.
import 'package:integration_test/integration_test_driver.dart';

Future<void> main() async {
  await integrationDriver();
}
