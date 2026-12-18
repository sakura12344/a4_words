/// 应用设置。键值对存储。
class AppSetting {
  final String key;
  final String value;

  const AppSetting({required this.key, required this.value});

  factory AppSetting.fromMap(Map<String, dynamic> map) {
    return AppSetting(
      key: map['key'] as String,
      value: map['value'] as String,
    );
  }

  Map<String, dynamic> toMap() {
    return <String, dynamic>{'key': key, 'value': value};
  }
}