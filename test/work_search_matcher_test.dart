import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:kikoeru_flutter/src/utils/tag_translations.dart';
import 'package:kikoeru_flutter/src/utils/work_search_matcher.dart';

/// 构造一份形如 work_metadata.json 的最小元数据
Map<String, dynamic> _meta({
  String? title,
  String? originalTitle,
  String? name,
  List<dynamic>? tags,
  List<dynamic>? vas,
}) {
  return <String, dynamic>{
    if (title != null) 'title': title,
    if (originalTitle != null) 'originalTitle': originalTitle,
    if (name != null) 'name': name,
    if (tags != null) 'tags': tags,
    if (vas != null) 'vas': vas,
  };
}

bool _hits(String text, String query) =>
    WorkSearchMatcher.matches(text, query);

void main() {
  group('编号匹配：RJ 号与纯数字 ID', () {
    test('完整 RJ 号命中', () {
      final text = WorkSearchMatcher.buildSearchText(workId: 289670);
      expect(_hits(text, 'RJ289670'), isTrue);
    });

    test('RJ 号不区分大小写', () {
      final text = WorkSearchMatcher.buildSearchText(workId: 289670);
      expect(_hits(text, 'rj289670'), isTrue);
      expect(_hits(text, 'Rj289670'), isTrue);
    });

    test('纯数字与数字子串命中', () {
      final text = WorkSearchMatcher.buildSearchText(workId: 289670);
      expect(_hits(text, '289670'), isTrue);
      expect(_hits(text, '8967'), isTrue);
    });

    test('五位编号的补零形式与原始数字都能搜到', () {
      // formatRJCode(15782) -> RJ015782
      final text = WorkSearchMatcher.buildSearchText(workId: 15782);
      expect(_hits(text, 'RJ015782'), isTrue);
      expect(_hits(text, '15782'), isTrue);
    });

    test('不依赖元数据：元数据缺失时编号仍可搜', () {
      final text = WorkSearchMatcher.buildSearchText(workId: 271938);
      expect(_hits(text, 'RJ271938'), isTrue);
    });
  });

  group('标题匹配', () {
    test('元数据标题的子串命中', () {
      final text = WorkSearchMatcher.buildSearchText(
        workId: 1,
        metadata: _meta(title: '【耳かき】癒しのひととき'),
      );
      expect(_hits(text, '耳かき'), isTrue);
      expect(_hits(text, '癒し'), isTrue);
    });

    test('★ 仅剩磁盘目录（无任务标题）时，元数据标题依然可搜', () {
      // 旧实现对「磁盘目录存在但无完成任务记录」的作品只比对 RJ 号，
      // 完全跳过标题分支，导致这类作品搜标题搜不到。此用例锁住该回归。
      final text = WorkSearchMatcher.buildSearchText(
        workId: 289670,
        taskTitle: null,
        metadata: _meta(title: '添い寝ボイス'),
      );
      expect(_hits(text, '添い寝'), isTrue);
    });

    test('任务标题作为元数据缺失时的兜底', () {
      final text = WorkSearchMatcher.buildSearchText(
        workId: 1,
        taskTitle: 'タスク側のタイトル',
        metadata: null,
      );
      expect(_hits(text, 'タスク側'), isTrue);
    });

    test('翻译前原标题也参与匹配（改过标题的作品仍能用原文搜到）', () {
      final text = WorkSearchMatcher.buildSearchText(
        workId: 1,
        metadata: _meta(
          title: '【中文译名】耳部按摩',
          originalTitle: '【耳かき】癒しのひととき',
        ),
      );
      expect(_hits(text, '中文译名'), isTrue);
      expect(_hits(text, '癒しのひととき'), isTrue);
    });
  });

  group('标签匹配', () {
    test('标签原始名命中', () {
      final text = WorkSearchMatcher.buildSearchText(
        workId: 1,
        metadata: _meta(tags: [
          {'id': 300, 'name': 'バイノーラル'},
          {'id': 301, 'name': 'ASMR'},
        ]),
      );
      expect(_hits(text, 'バイノーラル'), isTrue);
      expect(_hits(text, 'asmr'), isTrue, reason: '标签名同样不区分大小写');
    });

    test('★ 标签按当前语言的译名也能命中（避免「看着标签却搜不到」）', () {
      // 从真实译名表里挑一条「原始名」与「中文译名」确实不同的标签，
      // 否则本用例无论实现如何都会通过（假绿）。
      final sample = tagTranslations.entries.firstWhere(
        (e) {
          final raw = e.value['ja'] ?? e.value['en'] ?? '';
          final zh = e.value['zh'] ?? '';
          return raw.isNotEmpty &&
              zh.isNotEmpty &&
              zh != raw &&
              !raw.contains(zh);
        },
        orElse: () => throw StateError('译名表内没有中/外文不同的标签，用例样本无效'),
      );
      final tagId = sample.key;
      final rawName = sample.value['ja'] ?? sample.value['en']!;
      final zhName = sample.value['zh']!;

      final metadata = _meta(tags: [
        {'id': tagId, 'name': rawName},
      ]);

      // 不带 locale：只匹配原始名 —— 正是"看着中文标签却搜不到"的旧行为
      final withoutLocale = WorkSearchMatcher.buildSearchText(
        workId: 1,
        metadata: metadata,
      );
      expect(
        _hits(withoutLocale, zhName),
        isFalse,
        reason: '样本自检：译名若恰好是原文名的子串，本用例就测不出本地化差异',
      );

      // 带 locale：译名参与匹配
      final withLocale = WorkSearchMatcher.buildSearchText(
        workId: 1,
        metadata: metadata,
        locale: const Locale('zh'),
      );
      expect(_hits(withLocale, zhName), isTrue);
    });

    test('tags 缺失或为空时不崩，且不影响其它字段匹配', () {
      expect(
        _hits(
          WorkSearchMatcher.buildSearchText(
            workId: 1,
            metadata: _meta(title: 'タイトル'),
          ),
          'タイトル',
        ),
        isTrue,
      );
      expect(
        _hits(
          WorkSearchMatcher.buildSearchText(
            workId: 1,
            metadata: _meta(title: 'タイトル', tags: const []),
          ),
          'タイトル',
        ),
        isTrue,
      );
    });

    test('tags 形态异常（纯字符串列表）也不崩且可匹配', () {
      final text = WorkSearchMatcher.buildSearchText(
        workId: 1,
        metadata: _meta(tags: const ['タグA', 'タグB']),
      );
      expect(_hits(text, 'タグB'), isTrue);
    });
  });

  group('声优与社团匹配', () {
    test('声优名命中', () {
      final text = WorkSearchMatcher.buildSearchText(
        workId: 1,
        metadata: _meta(vas: [
          {'id': '1', 'name': '花澤香菜'},
        ]),
      );
      expect(_hits(text, '花澤'), isTrue);
    });

    test('社团名命中', () {
      final text = WorkSearchMatcher.buildSearchText(
        workId: 1,
        metadata: _meta(name: 'ホワイトサウンド'),
      );
      expect(_hits(text, 'ホワイト'), isTrue);
    });
  });

  group('边界行为', () {
    test('完全无关的查询不命中', () {
      final text = WorkSearchMatcher.buildSearchText(
        workId: 289670,
        metadata: _meta(title: '【耳かき】癒しのひととき', tags: [
          {'id': 1, 'name': 'ASMR'},
        ]),
      );
      expect(_hits(text, 'ぜんぜん関係ない語'), isFalse);
    });

    test('空白查询视为命中（等价于不过滤）', () {
      final text = WorkSearchMatcher.buildSearchText(workId: 1);
      expect(_hits(text, ''), isTrue);
      expect(_hits(text, '   '), isTrue);
    });

    test('★ 不跨字段误拼命中（字段之间必须隔离）', () {
      // 若实现改成直接字符串拼接，'abc' + 'def' 会让 'abcdef' 误命中
      final text = WorkSearchMatcher.buildSearchText(
        workId: 1,
        metadata: _meta(title: 'abc', name: 'def'),
      );
      expect(_hits(text, 'abcdef'), isFalse);
    });

    test('元数据整体为 null 时只按编号匹配', () {
      final text = WorkSearchMatcher.buildSearchText(workId: 42, metadata: null);
      expect(_hits(text, 'RJ42'), isTrue);
      expect(_hits(text, 'なんでも'), isFalse);
    });

    test('字段类型异常（tags/vas 非列表、name 非字符串）不抛异常', () {
      final text = WorkSearchMatcher.buildSearchText(
        workId: 1,
        metadata: <String, dynamic>{
          'title': 12345, // 非字符串
          'tags': 'not-a-list',
          'vas': <dynamic>[null, 42, <String, dynamic>{'name': null}],
        },
      );
      expect(_hits(text, 'RJ1'), isTrue);
    });
  });
}
