import 'dart:ui';

import 'string_utils.dart';
import 'tag_localizer.dart';

/// 「已下载」页作品搜索的匹配规则。
///
/// 单独抽成纯函数（不依赖 BuildContext、任务调度与文件系统），
/// 一是便于单测覆盖（页面里的过滤入口 `_filterTasks` 夹在
/// `StreamBuilder` 的 build 内，很难直接测），
/// 二是让"能搜到什么"这件事有一处可读的真相来源。
///
/// 匹配字段（任一命中即算匹配，全部转小写后做**子串包含**）：
/// 1. RJ 号（`RJ01234567`）与纯数字 ID；
/// 2. 作品标题 `title` 与翻译前原标题 `originalTitle`；
/// 3. 下载任务上记录的作品标题（元数据缺失时的兜底）；
/// 4. 标签名（原始名 + 当前语言的本地化名）；
/// 5. 声优名；
/// 6. 社团名（`name`）。
class WorkSearchMatcher {
  WorkSearchMatcher._();

  /// 把作品的各字段摊平成一段小写文本，字段之间用 `\n` 分隔。
  ///
  /// 用分隔符而不是直接拼接，是为了避免
  /// 「上一个字段的尾部 + 下一个字段的头部」被误拼成一次命中。
  ///
  /// [metadata] 为作品 `work_metadata.json` 的内容，允许为 null
  /// （仅剩磁盘目录、元数据尚未补全时会走到这里）。
  /// [taskTitle] 为下载任务上记录的作品标题，作为元数据缺失时的兜底。
  /// [locale] 决定标签使用哪一语言的译名参与匹配，为 null 时只用原始名。
  static String buildSearchText({
    required int workId,
    String? taskTitle,
    Map<String, dynamic>? metadata,
    Locale? locale,
  }) {
    final buffer = StringBuffer();

    // RJ 号与纯数字 ID：不依赖任何元数据，保证"按编号搜"永远可用
    _write(buffer, formatRJCode(workId));
    _write(buffer, workId.toString());

    _write(buffer, taskTitle);

    if (metadata != null) {
      _write(buffer, metadata['title']);
      _write(buffer, metadata['originalTitle']);
      _write(buffer, metadata['name']); // 社团名（对应 Work.name）
      _writeNamedField(buffer, metadata['tags'], locale: locale, localize: true);
      _writeNamedField(buffer, metadata['vas']);
    }

    return buffer.toString();
  }

  /// 查询词是否命中 [searchText]。空白查询视为命中（等价于不过滤）。
  static bool matches(String searchText, String query) {
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return true;
    return searchText.contains(normalized);
  }

  /// 追加 `[{'id': 1, 'name': 'xx'}, ...]` 这类"带 name 的列表"字段
  /// （标签 / 声优）。同时兼容纯字符串列表，避免个别来源的元数据形态不同。
  ///
  /// [localize] 为 true 时额外把当前语言的译名也写进去：标签在界面上显示的
  /// 是译名（如日文原文标签在中文界面显示中文），
  /// 只匹配原始名会让用户"看着这个标签却搜不到"。
  static void _writeNamedField(
    StringBuffer buffer,
    Object? rawList, {
    Locale? locale,
    bool localize = false,
  }) {
    if (rawList is! List) return;

    for (final item in rawList) {
      if (item is String) {
        _write(buffer, item);
        continue;
      }
      if (item is! Map) continue;

      final name = item['name'];
      _write(buffer, name);

      if (!localize || locale == null || name is! String) continue;
      final id = item['id'];
      if (id is! int) continue;
      _write(buffer, TagLocalizer.localize(id, name, locale));
    }
  }

  static void _write(StringBuffer buffer, Object? value) {
    if (value is! String) return;
    final trimmed = value.trim();
    if (trimmed.isEmpty) return;
    buffer.write(trimmed.toLowerCase());
    buffer.write('\n');
  }
}
