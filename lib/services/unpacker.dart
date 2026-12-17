/// Port of `src/utils/unpacker.ts` (Dean Edwards P.A.C.K.E.R. JS unpacker).
class PackerUnpacker {
  static bool detect(String source) {
    return source.replaceAll(' ', '').startsWith('eval(function(p,a,c,k,e,');
  }

  static String unpack(String source) {
    final args = _filterArgs(source);
    final payload = args.payload;
    final symtab = args.symtab;
    final radix = args.radix;
    final count = args.count;

    if (count != symtab.length) {
      throw FormatException('Malformed p.a.c.k.e.r. symtab.');
    }

    final unbaser = _Unbaser(radix);

    return payload.replaceAllMapped(RegExp(r'\b\w+\b'), (match) {
      final word = match.group(0)!;
      final index = radix == 1 ? int.parse(word) : unbaser.unbase(word);
      if (index >= 0 && index < symtab.length && symtab[index].isNotEmpty) {
        return symtab[index];
      }
      return word;
    });
  }

  static _PackerArgs _filterArgs(String src) {
    final juicers = [
      RegExp(
        r"\}\('(.*)', *(\d+|\[\]), *(\d+), *'(.*)'\.split\('\|'\), *(\d+), *(.*)\)\)",
        dotAll: true,
      ),
      RegExp(
        r"\}\('(.*)', *(\d+|\[\]), *(\d+), *'(.*)'\.split\('\|'\)",
        dotAll: true,
      ),
    ];

    for (final juicer in juicers) {
      final match = juicer.firstMatch(src);
      if (match != null) {
        try {
          return _PackerArgs(
            payload: match.group(1)!,
            radix: int.parse(match.group(2)!),
            count: int.parse(match.group(3)!),
            symtab: match.group(4)!.split('|'),
          );
        } catch (_) {
          throw const FormatException('Corrupted p.a.c.k.e.r. data.');
        }
      }
    }
    throw const FormatException(
      'Could not make sense of p.a.c.k.e.r data (unexpected code structure)',
    );
  }
}

class _PackerArgs {
  final String payload;
  final List<String> symtab;
  final int radix;
  final int count;

  _PackerArgs({
    required this.payload,
    required this.symtab,
    required this.radix,
    required this.count,
  });
}

class _Unbaser {
  static const Map<int, String> _baseAlphabets = {
    62: '0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ',
    95: "' !\"#\$%&'()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_`abcdefghijklmnopqrstuvwxyz{|}~'",
  };

  final int base;
  final Map<String, int> _dictionary = {};

  _Unbaser(this.base) {
    if (base < 2 || (base > 36 && base < 62 && !_baseAlphabets.containsKey(base))) {
      // Build custom subset from base-62 alphabet when 36 < base < 62.
      if (base > 36 && base < 62) {
        final alphabet = _baseAlphabets[62]!.substring(0, base);
        for (int i = 0; i < alphabet.length; i++) {
          _dictionary[alphabet[i]] = i;
        }
        return;
      }
    }

    if (base > 36) {
      final alphabet = _baseAlphabets[base] ??
          (base < 62 ? _baseAlphabets[62]!.substring(0, base) : null);
      if (alphabet == null) {
        throw ArgumentError('Unsupported base encoding: $base');
      }
      for (int i = 0; i < alphabet.length; i++) {
        _dictionary[alphabet[i]] = i;
      }
    }
  }

  int unbase(String value) {
    if (base >= 2 && base <= 36) {
      return int.parse(value, radix: base);
    }
    int ret = 0;
    final chars = value.split('').reversed.toList();
    int power = 1;
    for (int i = 0; i < chars.length; i++) {
      final digit = _dictionary[chars[i]];
      if (digit == null) {
        throw FormatException('Invalid digit "${chars[i]}" for base $base');
      }
      ret += power * digit;
      power *= base;
    }
    return ret;
  }
}
