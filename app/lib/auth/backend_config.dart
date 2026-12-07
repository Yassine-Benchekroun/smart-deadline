class BackendConfig {
  const BackendConfig._(this.url, this.publishableKey);

  final Uri url;
  final String publishableKey;

  static BackendConfig? fromEnvironment() => parse(
    const String.fromEnvironment('SUPABASE_URL'),
    const String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY'),
  );

  static BackendConfig? parse(String url, String key) {
    final address = Uri.tryParse(url);
    if (address == null ||
        address.scheme != 'https' ||
        address.host.isEmpty ||
        address.userInfo.isNotEmpty ||
        address.hasQuery ||
        address.hasFragment ||
        (address.path.isNotEmpty && address.path != '/') ||
        !RegExp(r'^sb_publishable_[a-zA-Z0-9_-]+$').hasMatch(key)) {
      return null;
    }
    return BackendConfig._(address, key);
  }
}
