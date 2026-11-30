import 'dart:developer' as developer;

void coreLog(String message) {
  assert(() {
    developer.log(message, name: 'keystone');
    return true;
  }());
}
