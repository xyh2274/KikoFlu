/// 日志文案的凭据脱敏。
///
/// 为什么需要：日志现在会**滚动落盘**，并且可以被导出/分享出去排查问题。
/// 而下载与接口日志天然会带上「带 token 的 URL」「Cookie 头」这类内容
/// （例如 `开始网络下载: url=https://host/api/media/x?token=...`）。
/// 不脱敏就等于把凭据写进了明文文件。
///
/// 策略：**只遮蔽值、保留键名**。这样既不会泄露，又仍能看出
/// 「这里本来是配置了 token 的」，不影响定位问题。
///
/// 幂等：重复处理已脱敏的文本结果不变。
library;

/// 被遮蔽后显示的占位符。
const String kMaskedValue = '***';

/// 需要遮蔽的键名（按长度降序，避免短的先匹配掉长的前缀）。
const List<String> sensitiveLogKeys = [
  'authorization',
  'refresh_token',
  'client_secret',
  'server_cookie',
  'access_token',
  'set-cookie',
  'signature',
  'password',
  'id_token',
  'api_key',
  'api-key',
  'apikey',
  'passwd',
  'cookie',
  'secret',
  'token',
  'auth',
  'sig',
  'pwd',
];

final String _keyAlternation = (List<String>.from(sensitiveLogKeys)
      ..sort((a, b) => b.length.compareTo(a.length)))
    .map(RegExp.escape)
    .join('|');

/// `?token=xxx` / `&api_key=xxx` 形式的 URL query。
final RegExp _queryPattern = RegExp(
  '([?&](?:$_keyAlternation)=)([^&\\s#]*)',
  caseSensitive: false,
);

/// `token: xxx` / `token=xxx` / `"cookie": "xxx"` 形式的键值对。
///
/// 分组：`1` = 键两侧的引号（可选，靠 `\1` 反向引用保证成对）、`2` = 键、
/// `3` = 分隔符、`4` = 值。
///
/// 三个刻意的设计：
/// - **值里排除 `&` 和 `#`**：否则 `?token=abc&page=2` 会把 `&page=2`
///   一并当成值吃掉，把 URL 剩余参数抹掉（曾被测试逮到）。
/// - **允许键被引号包裹**：JSON 形态 `{"api_key": "..."}` 里键后面跟的是
///   闭合引号而不是 `:`，不加这条匹配不到，等于没脱敏。
/// - **值恰为 `exists` / `empty` / `null` 时不遮**：这类是**状态行**
///   （如 `token: exists (120 chars)`），本身不含凭据；遮掉反而让排查时
///   看不出"到底配没配 token"，属于过度脱敏。`\b` 保证 `null123`
///   这类真值仍然会被遮。
final RegExp _pairPattern = RegExp(
  "(?<![\\w])([\"']?)($_keyAlternation)\\1(\\s*[:=]\\s*)"
  "(?!(?:exists|empty|null)\\b)"
  "(\"[^\"]*\"|'[^']*'|[^\\s,;)\\]}&#\"']+)",
  caseSensitive: false,
);

/// HTTP 头的**整行**：`Cookie: a=b; session=c; uid=1` 里 `session` 之后
/// 每一段都是凭据，只按分号前第一段遮蔽会漏掉后几段。
///
/// 另外 `LogInterceptor` 打印同名响应头（多条 `Set-Cookie`）时，会用
/// `\r\n\t` 把它们拼在同一条日志里，续行也必须一起吃掉。
///
/// 值里排除 `}`，以免把 `Map.toString()` 的右花括号一并吞掉（RFC 6265 保证
/// cookie 值不含 `}`，所以不影响遮蔽完整性）。
final RegExp _headerPattern = RegExp(
  r'\b(proxy-authorization|authorization|set-cookie|cookie)(\s*[:=]\s*)'
  r'[^\n}]+(?:\n\t[^\n]*)*',
  caseSensitive: false,
);

/// `Bearer xxx` / `Basic xxx` 形式的认证头。
final RegExp _schemePattern = RegExp(
  r'\b(bearer|basic)(\s+)([A-Za-z0-9._~+/=-]{4,})',
  caseSensitive: false,
);

/// 把日志文本里可能出现的凭据替换为 [kMaskedValue]。
///
/// 四条规则的**顺序有讲究**：
/// 1. 先整行吃掉 HTTP 头（`_headerPattern`）—— 它的值可能含分号分隔的多个
///    凭据或 `\r\n\t` 续行，交给后面的键值对规则只会遮住第一段；
/// 2. 再处理 `Bearer xxx` 这类 scheme。反例：`Authorization: Bearer abc`
///    若先跑键值对规则，值部分会在空格处停住、只吃掉 `Bearer`，
///    真正的凭据 `abc` 反而留在明文里（第 1 步已经覆盖了这个形态，
///    但裸写在正文里的 `Bearer xxx` 仍需这条兜住）；
/// 3. URL query；
/// 4. 其余键值对。
String sanitizeLogMessage(String input) {
  if (input.isEmpty) return input;
  var out = input.replaceAllMapped(
    _headerPattern,
    (m) => '${m.group(1)}${m.group(2)}$kMaskedValue',
  );
  out = out.replaceAllMapped(
    _schemePattern,
    (m) => '${m.group(1)}${m.group(2)}$kMaskedValue',
  );
  out = out.replaceAllMapped(
    _queryPattern,
    (m) => '${m.group(1)}$kMaskedValue',
  );
  out = out.replaceAllMapped(_pairPattern, (m) {
    final value = m.group(4) ?? '';
    // 值本身带引号时把引号留在原地，保持 JSON / 配置文本的结构可读。
    var quote = '';
    if (value.length >= 2) {
      final first = value[0];
      if ((first == '"' || first == "'") && value.endsWith(first)) {
        quote = first;
      }
    }
    final keyQuotes = m.group(1) ?? '';
    return '$keyQuotes${m.group(2)}$keyQuotes${m.group(3)}'
        '$quote$kMaskedValue$quote';
  });
  return out;
}
