import 'package:flutter_test/flutter_test.dart';
import 'package:kikoeru_flutter/src/services/log_sanitizer.dart';

void main() {
  group('sanitizeLogMessage - URL query', () {
    test('遮蔽 query 中的 token，保留其他参数', () {
      expect(
        sanitizeLogMessage('GET https://api/x?token=abc123&page=2'),
        'GET https://api/x?token=$kMaskedValue&page=2',
      );
    });

    test('遮蔽 & 分隔的 api_key', () {
      expect(
        sanitizeLogMessage('https://h/a?b=1&api_key=SECRET&c=2'),
        'https://h/a?b=1&api_key=$kMaskedValue&c=2',
      );
    });

    test('空值与普通参数不受影响', () {
      expect(
        sanitizeLogMessage('https://h/a?token=&id=7'),
        'https://h/a?token=$kMaskedValue&id=7',
      );
    });
  });

  group('sanitizeLogMessage - 键值对', () {
    test('token: 形式', () {
      expect(
        sanitizeLogMessage('开始下载 token: eyJhbGciOiJIUzI1NiJ9'),
        '开始下载 token: $kMaskedValue',
      );
    });

    test('token= 形式', () {
      expect(
        sanitizeLogMessage('token=abcdef'),
        'token=$kMaskedValue',
      );
    });

    test('JSON 引号形式保留引号结构', () {
      expect(
        sanitizeLogMessage('{"api_key": "abcdef"}'),
        '{"api_key": "$kMaskedValue"}',
      );
    });

    test('保留键名，只遮蔽值（便于定位"此处配了 token"）', () {
      final out = sanitizeLogMessage('password: hunter2');
      expect(out, contains('password'));
      expect(out, isNot(contains('hunter2')));
    });

    test('下划线键名优先于其子串（access_token 不被 token 规则截断）', () {
      expect(
        sanitizeLogMessage('access_token=AAA'),
        'access_token=$kMaskedValue',
      );
    });
  });

  group('sanitizeLogMessage - 认证头', () {
    test('Bearer 被完整遮蔽', () {
      // 加了 HTTP 头整行规则后，输出由 `*** ***`（键值对遮 Bearer + scheme 遮
      // token 的叠加产物）简化为单个占位符 —— 整行吃掉，遮蔽更彻底。
      expect(
        sanitizeLogMessage('Authorization: Bearer eyJ0eXAiOiJKV1Q'),
        'Authorization: $kMaskedValue',
      );
    });

    test('Basic 被完整遮蔽', () {
      final out = sanitizeLogMessage('Basic dXNlcjpwYXNz');
      expect(out, isNot(contains('dXNlcjpwYXNz')));
      expect(out, contains('Basic'));
    });

    // 回归：曾经先跑键值对规则，值在空格处停住只吃掉 'Bearer'，
    // 真正的凭据反而留在明文里。
    test('回归：Authorization: Bearer xxx 不能只遮蔽 Bearer', () {
      final out = sanitizeLogMessage('Authorization: Bearer abcdefgh');
      expect(out, isNot(contains('abcdefgh')));
    });
  });

  group('sanitizeLogMessage - 多值头与续行（摘取上游 PR #103 的缺口）', () {
    // 回归：值里排除分号是为了不误吃 URL 参数，但 Cookie 正是用分号分隔
    // 多个键值 —— 只遮第一段会让 session 等后续凭据全部明文留在日志里。
    test('Cookie 里分号分隔的每一段都要遮蔽', () {
      final out = sanitizeLogMessage(
        'Cookie: cf_clearance=abc; session=SECRET2; uid=42',
      );
      expect(out, isNot(contains('cf_clearance')));
      expect(out, isNot(contains('SECRET2')));
      expect(out, isNot(contains('42')));
      expect(out, 'Cookie: $kMaskedValue');
    });

    // 回归：LogInterceptor 把多条 Set-Cookie 用 \r\n\t 拼在同一条日志里，
    // 只遮首行会让第二、第三条的凭据全部漏出去。
    test('同名响应头的 \\r\\n\\t 续行要一起遮蔽', () {
      final out = sanitizeLogMessage(
        'set-cookie: a=1; Path=/\n\tb=2; Path=/\n\tc=3',
      );
      expect(out, isNot(contains('b=2')));
      expect(out, isNot(contains('c=3')));
      expect(out, 'set-cookie: $kMaskedValue');
    });

    test('Map 形态的头不吞掉右花括号', () {
      final out = sanitizeLogMessage('{Cookie: a=1; session=b}');
      expect(out, isNot(contains('session=b')));
      expect(out, endsWith('}'));
    });
  });

  group('sanitizeLogMessage - 状态行不过度脱敏', () {
    // 回归：`token: exists (120 chars)` 这类状态行不含凭据，
    // 遮掉会让排查时看不出"到底配没配 token"。
    test('exists / empty / null 保持原样', () {
      expect(
        sanitizeLogMessage('token: exists (120 chars)'),
        'token: exists (120 chars)',
      );
      expect(sanitizeLogMessage('token: empty'), 'token: empty');
      expect(sanitizeLogMessage('Stored token: null'), 'Stored token: null');
    });

    // 但真正以这些词开头的值仍必须遮蔽（`\b` 保证不是整词就不放过）
    test('null 后面还有内容时仍然遮蔽', () {
      final out = sanitizeLogMessage('token: nullabc123');
      expect(out, isNot(contains('nullabc123')));
    });
  });

  group('sanitizeLogMessage - 幂等与不误伤', () {
    test('重复处理结果不变', () {
      const samples = [
        'GET https://api/x?token=abc123&page=2',
        'Authorization: Bearer eyJ0eXAiOiJKV1Q',
        '{"api_key": "abcdef"}',
        'access_token=AAA',
      ];
      for (final s in samples) {
        final once = sanitizeLogMessage(s);
        expect(sanitizeLogMessage(once), once, reason: '二次处理应稳定: $s');
      }
    });

    test('普通日志不受影响', () {
      const plain = '发现临时文件，尝试断点续传: 已下载 123456 字节';
      expect(sanitizeLogMessage(plain), plain);
    });

    test('空串安全', () {
      expect(sanitizeLogMessage(''), '');
    });

    test('中文里的"口令"等词不会被误伤', () {
      const plain = '分段下载完成，共 12 个分片';
      expect(sanitizeLogMessage(plain), plain);
    });
  });

  group('sensitiveLogKeys', () {
    test('按长度降序排列，避免短键先匹配掉长键前缀', () {
      for (var i = 1; i < sensitiveLogKeys.length; i++) {
        expect(
          sensitiveLogKeys[i - 1].length,
          greaterThanOrEqualTo(sensitiveLogKeys[i].length),
        );
      }
    });
  });
}
