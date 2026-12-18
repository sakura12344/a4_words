# A4 Words

一款本地离线的英语单词记忆 App，基于 Flutter + SQLite，数据全部保存在设备本地。

## 功能

- **学习**：按词库分批学习新词，每 3 词为一组，学完自动进入统一回顾，回顾完成自动进入下一组。
- **统一回顾**：一组学完后回顾当天已学全部单词，只显示单词与词性；点「不认识」才展示释义。
- **间隔复习**：按 1/2/4/7/15/30 天分割复习曲线，认识则进入下一间隔，不认识则次日重来，连续 6 次认识毕业。
- **学习日历**：月视图展示每天新学词数，点选日期查看当天学、复习的全部单词。
- **补录**：把之前已背过的词按指定日期补进计划，自动按学习日到今日的间隔推算复习进度，不会全部堆到今日。
- **词库管理**：导入 JSON 词库、归档/删除词库、JSON 全量备份与恢复、数据库快照备份。
- **提醒**：每日学习与复习提醒，可自定义时间。

## 技术栈

- Flutter / Dart
- go_router（底部 Tab 使用 StatefulShellRoute.indexedStack 保持各页状态）
- provider（ChangeNotifier 状态管理）
- sqflite（本地 SQLite，含 schema 版本迁移）

## 运行

flutter pub get
flutter run

打包：

flutter build apk --release

产物位于 build/app/outputs/flutter-apk/app-release.apk。

## 目录结构

lib/
  app/        路由与主题
  data/       数据库与仓储层
  models/     数据模型
  pages/      页面
  services/   业务服务（学习、复习、日程、统计、导入备份）
  state/      全局状态
  widgets/    通用组件

## 说明

词库通过「我的 - 导入 JSON 词库」导入，格式为包含单词、音标、释义与词性的 JSON 数组。