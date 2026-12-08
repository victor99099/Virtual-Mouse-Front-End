class OpsConfig {
  static const String baseUrl = String.fromEnvironment(
    'OPS_BASE_URL',
    defaultValue: 'https://ops.deebugs.com',
  );
  static const String appId = 'mouse';
  static const String appName = 'Virtual Mouse';
  static const String whatsappUrl = 'https://wa.me/923112709619';
  static const String supportEmail = 'contact@deebugs.com';
}
