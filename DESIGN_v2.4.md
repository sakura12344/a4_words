# 记单词 App 业务设计基准（DESIGN.md）

> 本文件是后续开发的唯一业务设计基准。实现必须遵循「业务规则冻结清单」。文末「待确认事项」未经用户授权不得擅自定案；与待确认事项直接相关的分支必须按本文规定的临时规则运行，或保持为明确的开发阻塞项。
>
> - 版本：v2.4
> - 状态：设计修订完成；待用户确认后授权开发
> - 本次修订范围：补全数据库关系、分组与小测断点协议、每日统计幂等规则、归档过滤、备份恢复安全流程、JSON 恢复语义及对应测试。
> - 本次未修改：六项待确认事项的业务结论；未授权任何业务代码、数据库或依赖变更。

---

## 1. 业务规则冻结清单（不可擅自修改）

1. **单词来源**：单词来自用户通过 JSON 导入的词库；导入必须无损保留原始词库信息，包括 `word`、`defs`、`group`、`time`、`seq` 及未知字段。
2. **学习分组**：学习以 3 个单词为 1 组推进；优先尊重原始 `group`/`seq` 排序，无排序信息时按导入顺序自动每 3 词一组。最后不足 3 个词时形成 1–2 词的末组，不丢弃、不补造单词。
3. **今日新学统一回顾**：当日全部计划内学习组完成后，进入「今日新学统一回顾」，覆盖当天实际完成学习的所有单词。
4. **复习曲线**：单词学习后的第 1、2、4、7、15、30 天共 6 次复习，六次全部通过（认识）才毕业。
5. **按期复习日期锚定**：正常按时复习时，复习日必须精确等于学习日 +1/2/4/7/15/30 天。
6. **延期不堆叠**：下一次复习日从实际完成当前复习的日期起算；任一单词最多只有一个待复习任务，不因逾期产生多个任务。
7. **答错重置周期起点**：发生模糊/不认识后，阶段不归零；次日再次复习，之后下一次认识后的间隔从实际通过日期起算。
8. **复习结果三分法**：
   - 认识：进入下一阶段；
   - 模糊：不推进阶段，安排次日再次复习；
   - 不认识：不推进阶段，安排次日再次复习。
9. **学习与复习相互独立**：不强制先复习才能学习，也不强制先学习才能复习。每天可自由选择先学或先复习。
10. **数据安全**：原始词库、学习进度、复习记录、设置、日历统计全部支持备份与恢复；重复导入不得覆盖已有学习进度；备份恢复必须具备校验与失败回滚。

### 1.1 统一术语

| 术语 | 定义 |
|---|---|
| 学习日 | `study_date`，本地日历日期，格式 `YYYY-MM-DD` |
| day0 | 单词首次完成所属学习组事务的日期，即 `first_learned_date` |
| 阶段 `stage` | 已通过的复习次数，范围 0..6 |
| 计划组 | 用户在某次学习会话中确认创建的组；创建后即固定，不因后续词库变化而改变 |
| 组完成 | 该组卡片浏览、首次小测及错题复查流程全部完成，并成功提交完成事务 |
| 统一回顾 | 当日所有已完成新学单词的独立主动回忆环节，不改变 1/2/4/7/15/30 复习计划 |
| 归档词库 | 保留全部数据，但从正常学习、复习及词库入口排除的词库 |
| 逻辑重复词 | 同一词库内，执行 `trim()` 后再按 Dart `toLowerCase()` 规范化结果相同的单词 |

---

## 2. 总体架构

```text
lib/
├── main.dart
├── app/
│   ├── router.dart
│   └── theme.dart
├── models/
├── data/
│   ├── db_helper.dart
│   └── repositories/
├── services/
│   ├── import_service.dart
│   ├── study_service.dart
│   ├── schedule_service.dart
│   ├── daily_review_service.dart
│   ├── notification_service.dart
│   └── backup_service.dart
├── state/
└── pages/ + widgets/
```

职责边界：

- `db_helper.dart`：数据库单例、连接配置、建表、迁移、事务入口。
- Repository：只负责数据读写，不实现跨表业务流程。
- `import_service.dart`：JSON 解析、无损保存、标准化判重和导入报告。
- `study_service.dart`：会话创建、固定分组、组内小测、组完成事务和断点恢复。
- `daily_review_service.dart`：当日统一回顾队列、答错复查、完成判定。
- `schedule_service.dart`：复习日期计算、到期/逾期查询，核心逻辑为纯函数。
- `notification_service.dart`：读取设置和待办数量，负责本地通知调度。
- `backup_service.dart`：数据库快照、JSON 导出、校验、恢复和回滚。
- State/ChangeNotifier：只管理页面状态和临时 UI 状态；需要断点恢复的业务状态必须落库。

关键依赖（仅开发阶段添加，本设计阶段不添加）：`sqflite`、`path_provider`、`path`、`provider`、`go_router`、`intl`、`flutter_local_notifications`、`timezone`、`flutter_timezone`、`file_picker`。

---

## 3. 页面结构与导航

底部导航 5 Tab：首页 / 学习 / 复习 / 日历 / 我的。

| 路由 | 页面 | 核心职责 |
|---|---|---|
| `/` | 首页 | 今日新学、待复习、逾期数量、连续打卡；学习和复习为两个独立入口 |
| `/study` | 学习主页 | 选择未归档词库、选择本次组数、继续未完成会话 |
| `/study/session` | 组内学习 | 卡片全显、四选一小测、错题复查、断点恢复 |
| `/study/daily-review` | 今日新学统一回顾 | 当日新学词主动回忆、答错词队列末尾复查 |
| `/review` | 复习主页 | 逾期清单、今日到期清单、补过期入口 |
| `/review/session` | 复习卡片 | 认识/模糊/不认识；释义默认遮盖，可主动显示 |
| `/calendar` | 学习日历 | 月视图、当日新学与复习明细、连续打卡 |
| `/settings` | 我的/设置 | 词库管理、JSON 导入、提醒、备份与恢复 |

学习和复习共享 `word_progress`，但进入、退出、完成互不阻塞。

---

## 4. SQLite 数据库设计

### 4.1 数据库基础约束

- 文件：`a4_words.db`，位于应用私有目录。
- schema 版本：`PRAGMA user_version = 3`。
- v1→v2：`books` 增加 `archived`。
- v2→v3：增加标准化判重列及唯一索引；为学习会话补充词库外键；新增小测尝试、每日学习日、统一回顾明细和每日复习去重表。
- 每次打开数据库都必须在 `onConfigure` 执行 `PRAGMA foreign_keys = ON`，并立即查询确认值为 `1`。若未开启，数据库初始化失败，不允许继续执行业务写入。
- 所有日期使用本地日期字符串 `YYYY-MM-DD`；不存储时分秒作为业务日期。
- 所有跨表写入必须使用显式事务；事务失败时整体回滚。
- 数据库操作统一经 Repository/Service，不允许页面直接拼接业务 SQL。

### 4.2 词库与单词

```sql
CREATE TABLE books (
  id            INTEGER PRIMARY KEY AUTOINCREMENT,
  name          TEXT NOT NULL UNIQUE,
  description   TEXT,
  src_format    TEXT,
  raw_json      TEXT,
  imported_at   TEXT NOT NULL,
  archived      INTEGER NOT NULL DEFAULT 0 CHECK (archived IN (0,1))
);

CREATE TABLE words (
  id            INTEGER PRIMARY KEY AUTOINCREMENT,
  book_id       INTEGER NOT NULL REFERENCES books(id) ON DELETE CASCADE,
  word          TEXT NOT NULL,
  word_norm     TEXT NOT NULL DEFAULT '',
  phonetic      TEXT,
  example       TEXT,
  defs_raw      TEXT NOT NULL,
  src_group     INTEGER,
  src_time      TEXT,
  src_seq       INTEGER,
  import_order  INTEGER NOT NULL,
  raw_json      TEXT,
  UNIQUE (book_id, word),
  UNIQUE (book_id, word_norm)
);

CREATE TABLE word_defs (
  id            INTEGER PRIMARY KEY AUTOINCREMENT,
  word_id       INTEGER NOT NULL REFERENCES words(id) ON DELETE CASCADE,
  pos           TEXT,
  meaning       TEXT NOT NULL,
  seq           INTEGER NOT NULL,
  UNIQUE (word_id, seq)
);

CREATE INDEX idx_words_book_order
  ON words(book_id, import_order);

CREATE INDEX idx_words_book_group_seq
  ON words(book_id, src_group, src_seq);

-- 防止绕过 ImportService 时写入空规范化键
CREATE TRIGGER trg_words_word_norm_insert
BEFORE INSERT ON words
WHEN NEW.word_norm = ''
BEGIN
  SELECT RAISE(ABORT, 'word_norm is required');
END;

CREATE TRIGGER trg_words_word_norm_update
BEFORE UPDATE OF word_norm ON words
WHEN NEW.word_norm = ''
BEGIN
  SELECT RAISE(ABORT, 'word_norm is required');
END;
```

规则：

1. `word`、`defs_raw`、`raw_json`、`src_group`、`src_time`、`src_seq` 保留原始值，不做清洗覆盖。
2. `word_norm` 由应用层生成：`word.trim().toLowerCase()`；仅用于逻辑判重，不展示、不导出替代原始 `word`。
3. `import_order` 是词条首次进入该词库时的稳定顺序，从 0 递增；重复导入不得修改。
4. `UNIQUE(book_id, word_norm)` 是逻辑判重的数据库兜底。导入事务必须捕获唯一约束冲突并将其作为重复跳过，不得因单条重复导致整批数据损坏。
5. 迁移 v2→v3 时逐条回填 `word_norm`。若历史数据规范化后发生冲突，迁移必须整体回滚并报告冲突词库/词条；不得静默删除或合并历史记录。解决冲突须由用户确认后另行处理。
6. `books.name UNIQUE` 当前按原始字符串精确匹配；名称 trim/大小写归一规则仍属待确认事项，不得自行改变。

### 4.3 学习进度

```sql
CREATE TABLE word_progress (
  word_id              INTEGER PRIMARY KEY REFERENCES words(id) ON DELETE CASCADE,
  status               INTEGER NOT NULL DEFAULT 0 CHECK (status BETWEEN 0 AND 3),
  first_learned_date   TEXT,
  stage                INTEGER NOT NULL DEFAULT 0 CHECK (stage BETWEEN 0 AND 6),
  next_review_date     TEXT,
  last_review_date     TEXT,
  review_count         INTEGER NOT NULL DEFAULT 0,
  correct_count        INTEGER NOT NULL DEFAULT 0,
  unclear_count        INTEGER NOT NULL DEFAULT 0,
  wrong_count          INTEGER NOT NULL DEFAULT 0,
  mastered_date        TEXT
);

CREATE INDEX idx_progress_due
  ON word_progress(status, next_review_date);
```

状态值：

- `0`：未学，通常尚无 `word_progress` 行；若存在则仅作兼容状态。
- `1`：已学待首次复习，或 stage=0 的复习中词。
- `2`：stage≥1 且尚未毕业。
- `3`：已掌握，`stage=6` 且 `next_review_date IS NULL`。

不变式：

- 首次学习完成后创建进度行：`status=1`、`stage=0`、`first_learned_date=学习日`、`next_review_date=学习日+1`。
- `stage=6` 时必须 `status=3`、`next_review_date=NULL`、`mastered_date` 非空。
- `stage<6` 时不得标记为已掌握。
- 任一单词最多只有一个 `next_review_date`。

### 4.4 学习会话与分组

```sql
CREATE TABLE study_sessions (
  id                INTEGER PRIMARY KEY AUTOINCREMENT,
  book_id           INTEGER NOT NULL REFERENCES books(id) ON DELETE CASCADE,
  study_date        TEXT NOT NULL,
  plan_groups       INTEGER NOT NULL CHECK (plan_groups > 0),
  cur_group_index   INTEGER NOT NULL DEFAULT 0,
  phase             TEXT NOT NULL DEFAULT 'learning'
                    CHECK (phase IN ('learning','daily_review','done')),
  status            INTEGER NOT NULL DEFAULT 0 CHECK (status IN (0,1)),
  created_at        TEXT NOT NULL
);

CREATE INDEX idx_study_sessions_date
  ON study_sessions(study_date, status);

CREATE TABLE study_groups (
  id          INTEGER PRIMARY KEY AUTOINCREMENT,
  session_id  INTEGER NOT NULL REFERENCES study_sessions(id) ON DELETE CASCADE,
  seq         INTEGER NOT NULL,
  status      INTEGER NOT NULL DEFAULT 0 CHECK (status IN (0,1)),
  step        TEXT NOT NULL DEFAULT 'cards',
  UNIQUE (session_id, seq)
);

CREATE TABLE group_words (
  group_id        INTEGER NOT NULL REFERENCES study_groups(id) ON DELETE CASCADE,
  word_id         INTEGER NOT NULL REFERENCES words(id) ON DELETE CASCADE,
  position        INTEGER NOT NULL CHECK (position BETWEEN 1 AND 3),
  quiz_pending    INTEGER NOT NULL DEFAULT 0 CHECK (quiz_pending IN (0,1)),
  quiz_retry_done INTEGER NOT NULL DEFAULT 0 CHECK (quiz_retry_done IN (0,1)),
  PRIMARY KEY (group_id, word_id),
  UNIQUE (group_id, position)
);

CREATE INDEX idx_group_words_word ON group_words(word_id);
```

约束：

- `study_sessions.book_id` 必须外键关联 `books(id) ON DELETE CASCADE`。彻底删除词库时，会话、组和组词关联必须一并删除。
- 归档不触发删除；只有物理删除才级联清理。
- `group_words.position` 只允许 1、2、3 且同组唯一。末组允许只有 position 1，或 position 1、2。
- `plan_groups` 必须等于实际创建的 `study_groups` 数量；创建会话时在同一事务中创建会话、组和组词关联，不允许先创建空会话后异步补组。
- 会话创建后，组及其词条快照固定；后续导入的新词不自动插入已有会话。

### 4.5 小测尝试记录

```sql
CREATE TABLE group_quiz_attempts (
  id              INTEGER PRIMARY KEY AUTOINCREMENT,
  group_id        INTEGER NOT NULL REFERENCES study_groups(id) ON DELETE CASCADE,
  word_id         INTEGER NOT NULL REFERENCES words(id) ON DELETE CASCADE,
  question_order INTEGER NOT NULL,
  attempt_no      INTEGER NOT NULL,
  phase           TEXT NOT NULL CHECK (phase IN ('first','retry')),
  selected_option TEXT,
  correct_option  TEXT,
  is_correct      INTEGER NOT NULL CHECK (is_correct IN (0,1)),
  created_at      TEXT NOT NULL,
  UNIQUE (group_id, word_id, phase, attempt_no),
  FOREIGN KEY (group_id, word_id)
    REFERENCES group_words(group_id, word_id) ON DELETE CASCADE
);
```

- 四选一题的选项、用户选择、正确选项和正确性保存在本表；不得把四选一答案强行塞进 `activity_logs.result` 的三分法字段。
- `activity_logs(type='group_quiz')` 可作为简要事件审计：`result=0` 表示答对，`result=2` 表示答错；完整答题信息以本表为准。
- 每次答题必须在一个事务中写入 `group_quiz_attempts`、`activity_logs`、更新 `group_words` 和 `study_groups.step`。失败则该次答题不算完成，恢复后允许重答，不得出现日志已写而断点未前进的半状态。

### 4.6 每日学习日与统一回顾

```sql
CREATE TABLE daily_learning_days (
  study_date       TEXT PRIMARY KEY,
  plan_revision    INTEGER NOT NULL DEFAULT 0,
  planned_groups   INTEGER NOT NULL DEFAULT 0,
  all_groups_done  INTEGER NOT NULL DEFAULT 0 CHECK (all_groups_done IN (0,1)),
  review_done      INTEGER NOT NULL DEFAULT 0 CHECK (review_done IN (0,1)),
  all_done         INTEGER NOT NULL DEFAULT 0 CHECK (all_done IN (0,1)),
  updated_at       TEXT NOT NULL
);

CREATE TABLE daily_review_items (
  study_date       TEXT NOT NULL,
  word_id          INTEGER NOT NULL REFERENCES words(id) ON DELETE CASCADE,
  state            TEXT NOT NULL DEFAULT 'pending'
                   CHECK (state IN ('pending','retry_pending','done')),
  first_result     INTEGER,
  retry_done       INTEGER NOT NULL DEFAULT 0 CHECK (retry_done IN (0,1)),
  PRIMARY KEY (study_date, word_id)
);
```

规则：

- `daily_learning_days` 是某日计划组总量、计划修订版本和完成状态的权威来源。
- 每次创建当日新学习会话/追加组时，在同一事务中增加 `plan_revision`、更新 `planned_groups`，并将 `all_groups_done=0`、`review_done=0`、`all_done=0`。
- 当日全部会话中的计划组完成后，`all_groups_done=1`，统一回顾入口才解锁。
- 创建/追加组时，统一回顾立即重新锁定；之前完成的回顾记录保留，但不代表新版本计划已完成。
- `daily_review_items` 由当日已完成学习的词生成；新组完成后新增对应词条。每词每天最多一条回顾任务。
- 当日回顾所有词均完成（包含错词末尾复查）且 `all_groups_done=1` 后，设置 `review_done=1`、`all_done=1`。
- 没有创建学习计划的日期不自动标记 `all_done=1`。
- `daily_stats.all_done` 是 `daily_learning_days.all_done` 的日历展示冗余值，更新必须与其处于同一事务。

### 4.7 打卡明细、统计去重与设置

```sql
CREATE TABLE activity_logs (
  id            INTEGER PRIMARY KEY AUTOINCREMENT,
  word_id       INTEGER NOT NULL REFERENCES words(id) ON DELETE CASCADE,
  date          TEXT NOT NULL,
  type          TEXT NOT NULL
                CHECK (type IN ('learn','group_quiz','daily_review','review')),
  stage_before  INTEGER,
  stage_after   INTEGER,
  result        INTEGER,
  created_at    TEXT NOT NULL
);

CREATE INDEX idx_activity_date_type
  ON activity_logs(date, type);

CREATE TABLE daily_reviewed_words (
  date       TEXT NOT NULL,
  word_id    INTEGER NOT NULL REFERENCES words(id) ON DELETE CASCADE,
  PRIMARY KEY(date, word_id)
);

CREATE TABLE daily_stats (
  date            TEXT PRIMARY KEY,
  new_words       INTEGER NOT NULL DEFAULT 0,
  reviewed_words  INTEGER NOT NULL DEFAULT 0,
  learned_groups  INTEGER NOT NULL DEFAULT 0,
  all_done        INTEGER NOT NULL DEFAULT 0 CHECK (all_done IN (0,1))
);

CREATE TABLE app_settings (
  key   TEXT PRIMARY KEY,
  value TEXT NOT NULL
);
```

统计口径及事务规则：

1. `new_words`：组完成事务中，实际首次插入 `word_progress` 的词数；不是固定 +3。末组只有 1–2 词时按实际数量增加。每词只能首次学习一次。
2. `learned_groups`：仅当 `study_groups.status` 从 0 成功更新为 1 时 +1。必须检查更新影响行数；重复提交或恢复重试不得再次累加。
3. `reviewed_words`：仅 `type='review'` 的正式复习计入。写入正式复习结果的同一事务中执行 `INSERT OR IGNORE daily_reviewed_words(date,word_id)`；只有插入行数为 1 才将 `daily_stats.reviewed_words +1`。同日同词多次复习只计一次。
4. `daily_review` 和 `group_quiz` 不计入 `reviewed_words`，但保留事件日志。
5. `all_done`：严格同步 `daily_learning_days.all_done`，不得仅由页面临时推断。
6. 所有统计更新必须与触发它的业务状态变更处于同一个 SQLite 事务。
7. 词库物理删除后，明细日志/去重明细随词级联删除；`daily_stats` 保留为历史快照，不自动扣减。日历统计因此代表当时发生的历史活动，而非当前仍保留词条的重新计算结果。

---

## 5. JSON 导入机制

### 5.1 支持格式与无损原则

支持旧数组格式和新对象格式。旧格式示例：

```json
[
  {
    "word": "abandon",
    "defs": "v. 放弃；抛弃\nn. 放任，无约束",
    "group": 7,
    "time": "1-3",
    "seq": 2
  }
]
```

新格式示例：

```json
{
  "name": "四级核心词汇",
  "description": "高频词",
  "words": [
    {
      "word": "apple",
      "phonetic": "/ˈæpəl/",
      "defs": [{"pos":"n.","meaning":"苹果"}],
      "example": "An apple a day keeps the doctor away.",
      "group": 1,
      "time": "1-1",
      "seq": 2
    }
  ]
}
```

- `books.raw_json` 保存词库级原始 JSON。
- `words.raw_json` 保存每个单词对象原始 JSON。
- `defs_raw` 保存 `defs` 原始值；若源值是数组/对象，按 JSON 编码保存，不能先解析再覆盖。
- `src_time` 按原始值转成可逆字符串保存；同时原始类型和值仍在 `raw_json` 中。
- 未知字段只要存在于源对象中，必须保留在 `raw_json`。

### 5.2 释义结构化解析

支持：

1. 字符串：解析词性 token 与释义；未识别词性时 `pos=NULL`，整段作为 meaning。
2. 多行字符串：按换行拆分；分号仅在明确作为条目分隔符时拆分，不得拆散释义内部标点。
3. 字符串数组：每项按字符串规则解析。
4. 对象数组：读取 `pos` 与 `meaning`；未知对象字段仍由 `defs_raw/raw_json` 保留。
5. 空数组、空字符串或无法解析的 defs：该条目计入格式错误，不生成空释义词条。

`word_defs.seq` 从 0 开始，严格保持源释义顺序。解析器不得为了“看起来规范”重排释义。

### 5.3 导入判重与事务

流程：选择文件 → 解析 → 逐条校验 → 单事务写入有效条目 → 生成报告。

1. 词库匹配：当前按 `books.name` 精确相等查找同名词库；名称规范化规则待确认。
2. 单词判重：应用层生成 `word_norm = word.trim().toLowerCase()`；同一词库内相同 `word_norm` 视为重复。
3. `word` 原文不 trim、不改大小写；首次导入值始终保留。
4. 命中重复时跳过整个词条，不更新释义、例句、原始 JSON、来源字段或任何学习进度。
5. 通过数据库 `UNIQUE(book_id,word_norm)` 防止并发/旁路写入重复。所有导入写操作必须在事务中执行；唯一冲突按重复跳过处理。
6. 导入流程绝不写入或更新已有 `word_progress`。
7. 单条格式错误不影响其他有效条目；数据库级错误导致事务失败时整批回滚。
8. 报告：新增词数、重复跳过数、格式错误数、失败原因。

---

## 6. 学习模块状态机

### 6.1 单词学习态

```text
UNLEARNED --完成所属学习组--> LEARNING
stage=0
first_learned_date=当天
next_review_date=当天+1
```

- 单词学习进度以所属组完成事务为准，不在卡片首次呈现时单独落库。
- 卡片浏览与小测完成前，词不进入复习池。
- 组完成事务提交后，该组所有词同时首次学习。

### 6.2 学习分组生成规则

1. 创建会话时，在一个事务中读取该词库所有未学习词：`books.archived=0`，且不存在 `word_progress` 或进度状态为未学。
2. 当前可执行排序规则：有 `src_group/src_seq` 时按 `src_group ASC, src_seq ASC`；排序字段缺失时以 `import_order ASC` 作为稳定兜底。完整排序键相同时以 `import_order ASC, id ASC` 保证确定性。
3. **当前不把 `src_group` 直接解释为固定的三词组 ID**。按排序结果从头每 3 词切分；最后不足 3 词形成末组。此规则是当前冻结条款“优先排序、再每 3 词一组”的可执行实现。若用户确认 `group` 本身代表预置组号，必须另行授权调整。
4. 用户选择本次组数 N 时，N 不得超过可生成组数；创建 N 个组及其 `group_words` 快照。创建后新增导入词不改变现有会话。
5. 归档词库不允许新建学习会话；已存在会话若词库被归档，允许恢复/完成该会话，但不再生成新会话。

### 6.3 组内学习、小测与断点协议

**卡片阶段**

- 按 position 1..3 展示该组词条；单词、全部词性、全部释义默认可见。
- 卡片浏览状态不写库。若在卡片阶段退出，恢复后从当前组卡片第一页重新浏览。
- 卡片阶段完成后，将 `study_groups.step` 更新为 `quiz:first:1`。

**首次小测阶段**

- 每个词一道四选一题，顺序为 position 1→2→3（末组按实际词数）。
- `step='quiz:first:n'` 中 n 表示下一道待答题目的 position，不是上一题序号。
- 答对：记录一次 `phase='first'` 尝试，`quiz_pending` 保持 0。
- 答错：记录一次 `phase='first'` 尝试，设置该词 `quiz_pending=1`。
- 每题答完后，事务内推进到下一 position；最后一题完成后，若存在 `quiz_pending=1`，进入错题复查；否则进入组完成事务。

**错题复查阶段**

- 队列按 position 升序，只对首次小测答错的词复查一次。
- `step='quiz:retry:n'` 中 n 表示当前待复查队列中的 position；实际队列由 `quiz_pending=1 AND quiz_retry_done=0` 按 position 升序生成。
- 复查答题后，无论答对或答错，都设置 `quiz_retry_done=1`、`quiz_pending=0`。每个词最多复查一次，不无限循环。
- 复查题再次答错仍不影响该组学习完成；组内小测的目的为学习强化，不改变正式复习状态机。

**答题事务**

每道题的一个事务内必须完成：

1. 插入 `group_quiz_attempts`；
2. 插入 `activity_logs(type='group_quiz')`；
3. 更新对应 `group_words` 标记；
4. 更新 `study_groups.step` 为下一待答题或 `quiz:complete`。

任何一步失败则整题回滚，断点保持在当前题，恢复后重新作答。

**组完成事务**

当首次小测和错题复查全部完成后，单事务执行：

1. 条件更新 `study_groups.status=0` 为 1；若影响行数为 0，视为已完成，不重复累计。
2. 对组内每个词插入 `word_progress`，设置首次学习日期和 `next_review_date=study_date+1`；使用冲突保护，不覆盖已有进度。
3. 只对本事务实际新插入的进度行数量增加 `daily_stats.new_words`。
4. 仅当组状态确实从 0 变 1 时，`daily_stats.learned_groups +1`。
5. 为每个新学词创建 `daily_review_items`。
6. 更新 `study_groups.step='done'`、会话 `cur_group_index`。
7. 更新当日 `daily_learning_days` 与 `daily_stats` 的计划/完成状态。

组完成事务必须幂等；事务提交前异常退出则全部回滚，提交后重进不得重复学习、重复计数或重复创建回顾任务。

### 6.4 会话恢复、追加学习与统一回顾入口

- 同日存在未完成会话时，学习主页显示「继续上次未完成学习」。
- `cur_group_index` 指向当前组；`study_groups.step` 指向组内阶段和下一题。两者共同构成断点。
- 跨天不自动续接前一天的未完成组；已完成组保留，未完成组留存为未完成历史记录，不自动混入新一天计划。用户可从该会话继续完成，但学习日仍使用原 `study_date`，不得把旧词伪装为当天新学。
- 统一回顾入口只有在 `daily_learning_days.all_groups_done=1` 时解锁。
- 当日追加学习组时，创建组事务立即增加 `plan_revision` 并重置 `all_groups_done/review_done/all_done` 为 0；新增组全部完成后重新解锁统一回顾。
- 当日统一回顾范围为该日所有已完成学习组对应的词，不受词库数量和会话数量限制。

### 6.5 学习卡片显示规则（全量显示）

- 英文单词、全部词性、全部中文释义默认全部可见。
- 释义唯一来源为 `word_defs`，按 `seq` 升序显示。
- 学习卡片纯展示，不修改原始词库字段或 `word_progress`。
- 统一回顾不沿用本节显示规则，见 §6.6。

### 6.6 今日新学统一回顾（独立主动回忆）

- 默认显示英文单词和全部词性；所有中文释义默认隐藏。
- 每条 `word_defs` 释义独立显隐；点击某条只显示该条，再次点击重新隐藏。
- 切换单词时，当前词所有释义恢复隐藏。
- 显隐状态只保存在统一回顾页面内存中，不进入数据库、设置或备份。
- 统一回顾采用四选一；首次答错的词进入本轮队列末尾复查一次。复查答错不再重复入队。
- 回顾答案只记录 `activity_logs(type='daily_review')` 及对应回顾任务状态，不改变 `word_progress`、`stage` 或 day+1 首轮复习日期。
- `daily_review_items` 状态：`pending`（首次待答）、`retry_pending`（首次答错待复查）、`done`（本轮已完成）。
- 首次答错时更新 `first_result` 并置 `retry_pending`；首次答对直接置 `done`。复查无论对错均置 `done`、`retry_done=1`。
- 每次回顾答题的日志和任务状态必须在同一事务内更新；页面重建后可从未完成任务恢复。
- 所有任务 `done` 且当日计划组全部完成时，事务内设置 `daily_learning_days.review_done=1/all_done=1` 和 `daily_stats.all_done=1`。

---

## 7. 复习模块状态机

### 7.1 状态与阶段

- `stage=0..5`：尚未完成六次认识通过。
- `stage=6`：六次全部认识，毕业。
- `status=1`：已学待首次复习/阶段 0。
- `status=2`：已通过至少一次、尚未毕业。
- `status=3`：已掌握。

### 7.2 三结果事件

| 事件 | 阶段 | 下次复习日 | 状态 | 计数 |
|---|---|---|---|---|
| P，且 stage<5 | stage+1 | 今天 + `GAPS[原stage]` | stage+1 为 1..5 时 status=2 | review_count+1、correct_count+1 |
| P，且 stage=5 | stage=6 | NULL | status=3 | review_count+1、correct_count+1 |
| U | 不变 | 今天+1 | stage=0 则 1，否则 2 | review_count+1、unclear_count+1 |
| F | 不变 | 今天+1 | stage=0 则 1，否则 2 | review_count+1、wrong_count+1 |

每次正式复习都在同一事务中更新进度、写 `activity_logs(type='review')`、更新当日复习去重表和统计。

### 7.3 复习卡片显示规则（主动回忆）

- 英文单词和全部词性始终可见。
- 全部中文释义默认逐条遮盖。
- `pos=NULL` 时遮盖整行，不能泄露中文。
- 点击「显示释义」显示当前词全部释义；点击「隐藏释义」重新遮盖。
- 显隐仅为 UI 行为，不改变数据库数据或复习结果。

### 7.4 释义显隐状态

- 复习会话级内存状态 `revealed: Set<word_id>`。
- 进入复习页、页面重建、切换到下一词、退出复习时均清空当前词的显示状态。
- 显隐与 P/U/F 状态机完全隔离。
- 今日统一回顾使用另一套独立显隐状态，不复用本状态。

---

## 8. 复习算法

### 8.1 常量

```text
DAYS = [1, 2, 4, 7, 15, 30]
GAPS = [1, 2, 3, 8, 15]
```

`GAPS[s] = DAYS[s+1] - DAYS[s]`，只允许在 `stage` 为 0..4 时索引。

### 8.2 核心算法

```text
function review(word, eval, today):
    assert word.status in (1,2)
    assert word.stage in 0..5
    before = word.stage
    word.last_review_date = today

    if eval == PASS:
        if before == 5:
            word.stage = 6
            word.status = MASTERED
            word.mastered_date = today
            word.next_review_date = null
        else:
            word.stage = before + 1
            word.status = REVIEWING
            word.next_review_date = today + GAPS[before]
        word.correct_count += 1
    else:
        word.stage = before
        word.status = (before == 0 ? LEARNING : REVIEWING)
        word.next_review_date = today + 1
        if eval == UNCLEAR: word.unclear_count += 1
        if eval == FORGOT:  word.wrong_count += 1

    word.review_count += 1
    在同一事务写 activity_logs、daily_reviewed_words（INSERT OR IGNORE）、
    daily_stats（仅去重表实际插入时 reviewed_words +1）并保存 word_progress
```

### 8.3 日期一致性

按期复习时：

- 第 1 次 P：day0+1 后 next=当天+1，即 day0+2。
- 第 2 次 P：day0+2 后 next=当天+2，即 day0+4。
- 第 3 次 P：day0+4 后 next=当天+3，即 day0+7。
- 第 4 次 P：day0+7 后 next=当天+8，即 day0+15。
- 第 5 次 P：day0+15 后 next=当天+15，即 day0+30。
- 第 6 次 P：毕业，不再生成日期。

U/F 不推进阶段，`next_review_date=today+1`。之后 P 的间隔按当前未推进的 `stage` 取 `GAPS[stage]`；当 `stage=5` 时下一次 P 直接毕业，不访问 `GAPS[5]`。

### 8.4 逾期和到期查询

```sql
SELECT wp.*
FROM word_progress wp
JOIN words w ON w.id = wp.word_id
JOIN books b ON b.id = w.book_id
WHERE b.archived = 0
  AND wp.status IN (1,2)
  AND wp.next_review_date IS NOT NULL
  AND wp.next_review_date <= :today;
```

- 逾期：`next_review_date < today`。
- 今日到期：`next_review_date = today`。
- 逾期按逾期天数从大到小排序，其次按 `next_review_date`、`word_id` 稳定排序；今日到期排在逾期之后。
- 所有首页计数、复习页清单、通知数量必须使用同一归档过滤条件。
- `on_daily_rollover` 不需要写入任何单词状态；`mark_due/mark_overdue` 只是内存计算标签，不是数据库状态。
- `next_review_date > today` 的词不更新、不写库。

### 8.5 日期运算

- 使用本地日期的年月日构造日期对象，再执行 `add(Duration(days:n))` 或等价日历算法。
- 不使用固定秒数差推导日历日。
- 跨月、跨年和闰年必须通过单元测试。

---

## 9. 逾期任务管理与归档过滤

1. 正常学习/复习查询必须 join `books` 并过滤 `books.archived=0`。
2. 过滤范围包括：未学词池、可创建学习会话词池、due_list、逾期列表、首页数字、通知数量、复习会话候选词。
3. 归档不修改进度日期、不删除日志、不改变统计。
4. 取消归档后，原 `next_review_date` 不变；若该日期早于当天，恢复显示为逾期任务。
5. 归档前已经开始的会话允许恢复和完成；归档后不允许新建该词库的学习会话。
6. 逾期只有一个待办点，不生成补偿任务，不重置 stage。

---

## 10. 学习日历与统计

- 数据源：`daily_stats`、`activity_logs`、`daily_learning_days`。
- 月视图显示每日新学词数、正式复习词数、学习组数、当日计划是否全部完成。
- 点击日期显示当日新学词、正式复习清单、统一回顾结果及完成状态。
- 连续打卡规则：当天存在至少一条 `learn` 或 `review` 业务完成记录即计为学习活动日；仅打开 App、浏览卡片或查看释义不算打卡。
- 已毕业词总数从 `word_progress.status=3` 统计，并默认只统计未归档词库；历史日历快照不因归档变化而重算。
- `daily_stats` 是事务维护的日快照，不通过页面打开时临时累加日志。

---

## 11. 本地通知

- 使用 `flutter_local_notifications` 与 `timezone`。
- 学习提醒默认 20:00；今日无已完成学习活动时触发。
- 复习提醒默认 20:30；存在到期/逾期任务时触发，文案携带数量。
- 计算通知数量时必须排除归档词库。
- 设置变更、应用启动、日期切换后重新调度；先取消本应用管理的通知，再按设置注册，避免重复。
- 不得用全局 `cancelAll` 误取消未来新增的其他通知类别；通知 ID/类别必须由本应用统一管理。
- Android 权限与平台配置按目标 SDK 适配；iOS 必须实现通知权限申请与调度授权流程。平台权限被拒绝时不影响学习/复习核心功能。
- 通知点击通过路由深链进入对应页面；进入后仍重新查询当前数据，不能信任通知发出时的旧数量。

---

## 12. 数据备份与恢复

### 12.1 数据库文件备份

首选 `VACUUM INTO` 创建一致性快照：

1. 在应用数据库锁内暂停新的写入请求。
2. 确保快照目标路径不存在；路径必须位于应用可写目录。
3. 对 SQL 字符串中的单引号进行安全转义；路径不得来自未经校验的用户输入。
4. 执行 `VACUUM INTO` 生成快照。
5. 关闭快照文件连接，执行 `PRAGMA integrity_check`，必须返回 `ok`。
6. 计算快照文件 SHA-256。
7. 将快照文件与外部 manifest 一并导出到用户选择的位置。

manifest 至少包含：应用标识、应用版本、schema 版本、导出时间、数据库文件名、数据库文件 SHA-256。数据库内部可保存 schema 元信息，但**不得把数据库文件自身的 SHA-256 写入该数据库内部再计算**，避免自引用哈希。

### 12.2 备份降级方案

若当前 SQLite 不支持 `VACUUM INTO`：

1. 暂停所有数据库写入，等待正在执行的事务结束。
2. 在唯一数据库连接上执行 `PRAGMA wal_checkpoint(TRUNCATE)`。
3. 检查 checkpoint 返回值：`busy=0` 且已 checkpoint 帧数与日志帧数一致；不满足则中止备份，不得继续复制。
4. 关闭数据库的全部连接/句柄。
5. 确认 WAL 内容已 checkpoint，数据库连接已关闭后，只复制主数据库文件。
6. 重新打开数据库并恢复写入。
7. 对副本执行 `integrity_check` 并计算 SHA-256。
8. 不得在连接仍打开或仍有写入时直接复制在线主库；不得把未经验证的主库、WAL、SHM 三件套当作可靠快照。

若平台无法保证上述条件，备份必须失败并提示用户，不得静默退化为不一致复制。

### 12.3 数据库备份恢复

恢复必须使用 staging 文件，不得直接覆盖正在使用的数据库。

```text
restore(backupFile, manifest):
  1. 自动备份当前数据库，成功后才继续
  2. 将备份复制到应用私有目录的 staging 文件
  3. 校验 manifest SHA-256
  4. 以只读方式打开 staging：
       integrity_check == 'ok'
       user_version 属于支持范围
       必需表/列齐全
       外键检查无错误（foreign_key_check 结果为空）
  5. 若版本较旧：先在 staging 副本执行迁移，再重复完整校验
  6. 关闭所有数据库连接，等待所有事务结束
  7. 删除旧数据库关联的 -wal/-shm sidecar（仅在所有连接关闭后）
  8. 将当前主库改名为 .bak，再将 staging 原子改名为主库
  9. 重新打开数据库，开启并验证 foreign_keys=1
 10. 执行 integrity_check、foreign_key_check 和关键表 smoke test
 11. 全部成功后删除 .bak；任一步失败则关闭新库、清理新库 sidecar、
     恢复 .bak 并重新打开验证
```

- 原库 `.bak` 在新库全部验证成功前不得删除。
- rename 必须在同一文件系统/目录内完成；若平台不保证原子 rename，应使用安全复制到临时目标并校验后再切换。
- 恢复失败不得改变当前可用数据；错误信息应说明失败阶段。
- 恢复结束后重新计算并调度通知，不恢复操作系统中已经过期的通知队列。

### 12.4 JSON 备份导出

JSON 备份包含：

- `meta`：app、format_version、schema_version、exported_at。
- `books`、`words`、`word_defs`、`word_progress`。
- `study_sessions`、`study_groups`、`group_words`、`group_quiz_attempts`。
- `daily_learning_days`、`daily_review_items`。
- `activity_logs`、`daily_reviewed_words`、`daily_stats`、`app_settings`。
- 每个 section 的记录数和 SHA-256 checksum；checksum 对该 section 的规范化 JSON 字节计算，字段顺序和编码规则固定。

### 12.5 JSON 恢复语义

恢复界面必须让用户明确选择「合并」或「完整替换」，并展示将影响的数据范围。

**合并（merge）**

- 不删除当前任何数据。
- 词库按当前 `books.name` 精确匹配；不存在则新增，存在则复用。
- 单词按 `word_norm` 匹配；不存在则新增，存在则跳过，绝不覆盖当前单词字段或进度。
- 只为本次新增的词条恢复其 `word_progress`、释义和原始字段；已有词条的进度不被备份数据覆盖。
- 会话/组/组词/小测记录仅在其关联词条均成功映射且不会与现有会话主键冲突时恢复；无法安全映射的会话记录跳过并计入报告。
- `activity_logs` 仅恢复关联到本次新增词条的记录；避免对当前已有词重复追加历史事件。
- `daily_stats` 对当前已存在日期不做数值相加（避免重复导入导致双计）；只补入当前不存在日期的快照。
- `daily_learning_days` 与 `daily_review_items` 仅补入不存在日期/词条的记录；已有日期的计划状态以当前数据库为准。
- `app_settings` 不覆盖当前设置；仅补入当前不存在的键。
- 合并完成后报告新增、跳过、无法映射和失败数量。

**完整替换（replace）**

- 明确警告：当前 App 内全部数据将被备份文件中的数据整体替换。
- 用户二次确认后，在单一事务中清空并按外键顺序重建所有业务表数据，包括设置、统计、进度、日志和学习会话。
- 保留导入文件中的主键关系；按依赖顺序插入，恢复后执行 `foreign_key_check`。
- 任一步失败整笔事务回滚，当前数据保持不变。
- 不允许把「完整替换」实现成只覆盖词库而保留旧进度/旧统计的混合状态。

### 12.6 词库归档与彻底删除

| 操作 | 行为 | 数据影响 |
|---|---|---|
| 归档 | 默认操作 | `books.archived=1`；保留词条、进度、会话、日志、统计 |
| 取消归档 | 恢复可见 | `books.archived=0`；进度和日期不变，逾期词重新进入待办 |
| 彻底删除 | 归档后再二次确认，并先完成自动备份 | 删除 book，并级联删除其 words、defs、progress、logs、sessions、groups、group_words、小测记录及每日词条关联 |

删除规则：

1. 彻底删除必须按「归档 → 二次确认 → 自动备份成功」顺序执行。
2. 自动备份失败时禁止删除。
3. `daily_stats` 保留为历史快照，不因词库删除而扣减；`app_settings` 不受影响。
4. 删除后执行 `PRAGMA foreign_key_check`，结果必须为空。
5. 数据库迁移和删除测试必须验证 `study_sessions` 及其下级表一并清理。

---

## 13. 业务需求 × 表结构追溯矩阵

| 需求 | 表/字段 | 实现约束 |
|---|---|---|
| JSON 原始数据无损 | books/words/defs_raw/raw_json/src_* | 原始字段不被规范化覆盖 |
| 逻辑判重 | words.word_norm | 应用层规范化 + 数据库唯一约束 |
| 3 词分组 | study_sessions/study_groups/group_words | 创建会话时固定快照，末组可不足 3 词 |
| 小测断点 | study_groups.step/group_words | step 表示下一题；答题事务原子推进 |
| 小测答案记录 | group_quiz_attempts | 四选一答案与三分法正式复习结果分离 |
| 组完成幂等 | study_groups.status | 仅 0→1 时累计统计 |
| 统一回顾 | daily_learning_days/daily_review_items | 计划版本、锁定状态、错题复查均持久化 |
| 复习状态机 | word_progress | stage、status、next_review_date 不变式 |
| 正式复习去重 | daily_reviewed_words | `(date,word_id)` 唯一 |
| 每日统计 | daily_stats | 与业务写入同事务更新 |
| 归档 | books.archived | 所有学习/复习/通知查询一致过滤 |
| 级联删除 | 全部外键 | book 删除时会话和词级关联均清理 |
| 数据库备份恢复 | 快照、manifest、staging、.bak | 校验、原子切换、失败回滚 |
| JSON 备份恢复 | 所有数据 section | merge/replace 语义明确且可报告 |

---

## 14. 关键业务测试用例

### 14.1 正常复习

```text
learn=2026-06-01
到期日必须依次为 06-02、06-03、06-05、06-08、06-16、07-01。
六次 P 后 stage=6、status=3、next_review_date=NULL。
```

### 14.2 延迟复习

```text
learn=2026-06-01，首轮 06-02 未复习，06-05 才复习：
06-05 P -> next=06-06
06-06 P -> next=06-08
06-08 P -> next=06-11
06-11 P -> next=06-19
06-19 P -> next=07-04
07-04 P -> 毕业
任何时刻该词只有一个 next_review_date。
```

### 14.3 连续答错

```text
06-02 U -> stage=0,next=06-03
06-03 F -> stage=0,next=06-04
06-04 F -> stage=0,next=06-05
06-05 P -> stage=1,next=06-06
```

### 14.4 中途答错后周期锚点重置

```text
06-08 U（stage=3）-> stage=3,next=06-09
06-09 P -> stage=4,next=06-17
结果必须为 06-17，不得回到原计划 06-16。
```

### 14.5 跨月、跨年、闰年

- `2026-12-18 + [1,2,4,7,15,30]` → `12-19,12-20,12-22,12-25,01-02,01-17`。
- `2026-12-31 + 1` → `2027-01-01`。
- `2028-02-28 + [1,2,4,7,15,30]` → `02-29,03-01,03-03,03-06,03-14,03-29`。
- `2027-02-28 + [1,2,4,7,15,30]` → `03-01,03-02,03-04,03-07,03-15,03-30`。

### 14.6 分组与排序

- 相同输入、相同数据库内容，每次生成的分组顺序必须完全一致。
- 有 `src_group/src_seq` 的词按定义排序；缺字段时按 `import_order` 兜底；完整排序键相同时按 `id`。
- 每组最多 3 词；末组可为 1 或 2 词；不丢词、不重复词。
- 归档词库不得进入新学习池。
- 创建会话后再导入新词，不得改变已创建组的词条快照。

### 14.7 小测断点与事务一致性

- 组内首次小测第 3 题退出，重进仍回到下一道未答题，不重复推进。
- 首次答错的词只进入错题复查一次。
- 错题复查再次答错后不得再次入队。
- 每次答题的 attempt、activity_log、group_words 标记和 step 必须同时提交或同时回滚。
- 组完成事务重复调用不得重复插入进度、重复增加 `new_words/learned_groups` 或重复创建回顾任务。
- 末组只有 1–2 词时小测题数和统计按实际词数执行。

### 14.8 统一回顾

- 计划组未全部完成时入口禁用。
- 全部完成后入口解锁，范围覆盖当天所有已完成学习组。
- 首次答错词进入队列末尾，只复查一次。
- 退出后可恢复未完成题目。
- 回顾完成后追加学习组，入口重新锁定；新组完成后回顾范围包含新增词。
- 回顾作答不修改 `word_progress` 和首轮 day+1 日期。
- 释义逐条显隐只影响 UI，切词全部隐藏。

### 14.9 每日统计幂等

- 末组 2 词完成，`new_words` 只增加 2。
- 同一组完成事务重复执行，`learned_groups` 只增加 1。
- 同一词同日正式复习多次，`reviewed_words` 只增加 1。
- `group_quiz`、`daily_review` 不增加 `reviewed_words`。
- 新增当日学习组后 `all_done=0`；所有组及回顾完成后 `all_done=1`。
- 所有统计变化与业务记录在同一事务提交。

### 14.10 归档与删除

- 归档词库的单词不出现在未学池、due_list、逾期列表、首页计数、通知数量。
- 取消归档后，原 next_review_date 不变；逾期词重新显示。
- 彻底删除词库后，books、words、word_defs、word_progress、study_sessions、study_groups、group_words、group_quiz_attempts、activity_logs、daily_review_items、daily_reviewed_words 关联数据无孤儿行。
- `daily_stats` 和 `app_settings` 保留。
- 删除前自动备份失败时不得删除。

### 14.11 数据库约束与迁移

- 每次数据库连接 `PRAGMA foreign_keys=1`。
- 插入无效外键必须失败。
- 删除 book 后所有下级关联级联删除。
- `group_words.position` 为 0 或 4 时被 CHECK 拒绝；重复 position 被 UNIQUE 拒绝。
- 同词库 `Apple`、` apple `、`APPLE` 只能保留一条逻辑记录。
- v2→v3 迁移成功后 user_version=3；迁移任一步失败则整体回滚。
- 历史数据标准化后发生冲突时迁移中止，不得丢词。

### 14.12 备份与恢复

- `VACUUM INTO` 备份可独立打开，`integrity_check=ok`，SHA-256 与 manifest 一致。
- WAL 降级路径必须验证 checkpoint 结果并在所有连接关闭后复制；模拟 busy 时备份中止。
- 备份期间并发写入必须被暂停或排队，不允许快照半写入。
- 恢复前校验失败时原库完全不变。
- 恢复切换后验证外键、完整性和关键表；模拟二次校验失败必须回滚到 `.bak`。
- 替换数据库前关闭所有连接并处理旧 `-wal/-shm`；恢复后不得把旧 WAL 应用到新库。
- JSON merge 不覆盖已有词条/进度；JSON replace 完整替换所有数据；两种模式均可失败回滚。

### 14.13 卡片显隐

- 学习卡片默认显示所有释义。
- 复习卡片默认遮盖所有释义，`pos=NULL` 时整行遮盖。
- 今日统一回顾逐条显隐，切词全隐。
- 任何显隐操作均不修改原始词库、进度、复习结果或备份内容。

---

## 15. 待确认事项（未经授权不实现）

以下事项继续保持待确认；不得由开发人员或 AI 擅自作出业务定案。

1. **原始 JSON 样例/规范**：用户提供真实 JSON 片段后，核对 `defs`（字符串/数组）、`time` 的实际含义及边界。当前解析器按 §5 的通用兼容规则处理，未知字段保留原始 JSON。
2. **源数据 `group` 语义**：当前可执行实现仅将 `group/seq` 作为排序依据，排序后每 3 词切分；若 `group` 实际代表预置三词组号，需用户授权后调整分组算法。不得直接假设 `group` 就是组 ID。
3. **统一回顾与复习计划的关系**：当前统一回顾仅记回顾结果，不改变正式复习计划；答错词是否加入次日额外日程仍待确认。当前不得加入额外日程。
4. **重复导入策略**：当前同名词库 merge 新词、重复词跳过，不更新释义/例句；是否增加“仅更新释义/例句但不影响进度”模式待确认。当前不得实现更新模式。
5. **模糊计数口径**：当前模糊单独计数，不推进阶段；是否纳入其他正确率统计待确认。模糊不得计作通过，六次毕业规则不得改变。
6. **复习时间点**：当前仅提供提醒时间，不限制用户实际复习时间；是否增加固定复习时段待确认。

---

## 16. 开发执行边界与验收顺序

### 16.1 开发前置条件

- 用户明确授权开发后才可创建/修改业务代码、数据库、配置和依赖。
- §15 第 1、2 项未确认时，导入和分组实现严格按 §5、§6.2 当前临时规则执行；不得擅自把 `group` 当作固定组 ID。
- 若真实 JSON 与 §5 的解析规则不兼容，先暂停相关导入功能并向用户报告，不得静默丢字段。
- 数据库迁移必须先完成备份；迁移失败回滚。
- 本文档没有定义的业务行为，不得自行补充为产品规则；先报告并请求授权。

### 16.2 推荐开发顺序

1. 数据库 v3 schema、迁移、外键和 Repository。
2. JSON 解析/导入、无损字段、标准化判重。
3. 复习算法纯函数与单元测试。
4. 学习会话、固定分组、组内小测、断点与幂等组完成。
5. 今日新学统一回顾及追加组版本控制。
6. 正式复习流程、遮盖显隐和统计。
7. 日历、归档过滤、通知。
8. 数据库备份、JSON 备份恢复、失败回滚。
9. 全量集成测试和真机验收。

### 16.3 完成验收标准

- §14 所有必测用例通过。
- 数据库 `foreign_key_check` 无结果，`integrity_check=ok`。
- 所有事务具有幂等保护；异常退出恢复后无重复统计、重复学习或孤儿数据。
- 归档过滤在所有业务入口一致。
- 数据库备份可恢复；JSON merge/replace 行为与 §12.5 一致。
- 不存在未经用户授权的业务规则变更。

---

## 17. 变更记录

| 版本 | 变更 |
|---|---|
| v1.0 | 初稿：页面、SQLite、JSON 导入、学习分组、统一回顾、复习曲线、逾期、日历、通知、备份恢复 |
| v2.0 | 补充原始 JSON 无损保存、复习算法、三结果状态机、学习会话与断点、备份校验回滚、追溯矩阵和测试 |
| v2.1 | 增加学习卡片全显、复习卡片主动回忆遮盖与显隐状态 |
| v2.2 | 今日新学统一回顾定为独立主动回忆模式 |
| v2.3 | 删除 sleep 状态；强制外键；引入一致性快照备份；增加归档、判重、统计口径和组位置约束 |
| v2.4 | ① schema 升至 v3，补齐 study_sessions.book_id 外键及完整级联关系；② 增加 word_norm 唯一约束和安全迁移规则；③ 明确组生成、末组不足 3 词及稳定排序；④ 新增 group_quiz_attempts，定义四选一答题日志、错题复查和断点协议；⑤ 新增 daily_learning_days/daily_review_items，定义统一回顾持久化、追加组重新锁定和完成判定；⑥ 统计改为实际词数、条件更新和唯一去重表，保证幂等；⑦ 统一归档过滤范围；⑧ 备份改为快照+外部 manifest，明确 WAL 降级安全条件、sidecar 处理和恢复回滚；⑨ 定义 JSON merge/replace 的数据范围；⑩ 补齐迁移、删除、恢复和并发一致性测试；⑪ 六项待确认事项保留未定案。 |
