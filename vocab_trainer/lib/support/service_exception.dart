// A problem with an online service (Azure's speech service; in the AI app,
// Claude too), with a message meant for the user.

class ServiceException implements Exception {
  ServiceException(this.message);

  final String message;

  @override
  String toString() => message;
}
