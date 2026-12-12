/// 服务端 `/v1/version` 的响应。
class UpdateInfo {
  const UpdateInfo({
    required this.versionCode,
    required this.versionName,
    required this.notes,
    required this.abi,
    required this.url,
    required this.size,
    required this.sha256,
  });

  final int versionCode;
  final String versionName;
  final String notes;
  final String abi;
  final String url;
  final int size;
  final String sha256;

  factory UpdateInfo.fromJson(Map<String, dynamic> json, String serverUrl) {
    final apk = json['apk'] is Map
        ? Map<String, dynamic>.from(json['apk'] as Map)
        : const <String, dynamic>{};
    final rawUrl = apk['url']?.toString() ?? '';
    final base = serverUrl.replaceAll(RegExp(r'/+$'), '');
    return UpdateInfo(
      versionCode: (json['version_code'] as num?)?.toInt() ?? 0,
      versionName: json['version_name']?.toString() ?? '',
      notes: json['notes']?.toString() ?? '',
      abi: apk['abi']?.toString() ?? '',
      url: rawUrl.isEmpty
          ? ''
          : rawUrl.startsWith('http')
              ? rawUrl
              : '$base$rawUrl',
      size: (apk['size'] as num?)?.toInt() ?? 0,
      sha256: apk['sha256']?.toString() ?? '',
    );
  }

  /// 只有服务端版本号严格大于本机时才提示。
  static bool isNewer(int latestCode, int currentCode) => latestCode > currentCode;

  String get sizeLabel {
    if (size <= 0) return '';
    final mb = size / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }
}