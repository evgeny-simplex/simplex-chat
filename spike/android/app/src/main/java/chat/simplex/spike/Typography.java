package chat.simplex.spike;

import android.graphics.Paint;
import android.graphics.Typeface;
import android.text.Layout;
import android.text.PrecomputedText;
import android.text.SpannableString;
import android.text.Spanned;
import android.text.TextDirectionHeuristics;
import android.text.TextPaint;
import android.text.style.ForegroundColorSpan;
import android.text.style.StyleSpan;
import android.util.DisplayMetrics;
import android.util.TypedValue;
import java.nio.charset.StandardCharsets;

final class Typography {
  static final int BOLD = 1, ITALIC = 2;
  static final int PRIMARY = 0xff1c1b1f;

  final PrecomputedText.Params[] params;
  final int[] colors = {PRIMARY, 0xff6e6e73, 0xff8e8e93, 0xffffffff};
  private final int[] paints = {0, 0xffffffff, 0xff0088ff, 0, 0, 0, 0, 0, 0, 0, 0xffef9a9a, 0xfff48fb1, 0xffce93d8, 0xff9fa8da, 0xff81d4fa, 0xff80cbc4, 0xffc5e1a5, 0xffffcc80};

  Typography(DisplayMetrics metrics) {
    params = new PrecomputedText.Params[] {
      params(metrics, 16, Typeface.create("sans-serif-medium", Typeface.NORMAL)),
      params(metrics, 15, Typeface.DEFAULT),
      params(metrics, 13, Typeface.DEFAULT),
      params(metrics, 12, Typeface.DEFAULT_BOLD),
    };
  }

  int paint(int role) {
    return role >= 0 && role < paints.length ? paints[role] : 0;
  }

  private static PrecomputedText.Params params(DisplayMetrics metrics, float sp, Typeface typeface) {
    TextPaint paint = new TextPaint(Paint.ANTI_ALIAS_FLAG);
    paint.setTextSize(TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_SP, sp, metrics));
    paint.setTypeface(typeface);
    return new PrecomputedText.Params.Builder(paint)
        .setBreakStrategy(Layout.BREAK_STRATEGY_HIGH_QUALITY)
        .setHyphenationFrequency(Layout.HYPHENATION_FREQUENCY_NONE)
        .setTextDirection(TextDirectionHeuristics.FIRSTSTRONG_LTR)
        .build();
  }

  static CharSequence spanned(byte[] utf8, int[] runs) {
    String s = new String(utf8, StandardCharsets.UTF_8);
    if (runs.length == 0) return s;
    SpannableString text = new SpannableString(s);
    for (int i = 0; i + 3 < runs.length; i += 4) {
      int start = utf16(utf8, runs[i]), end = Math.min(s.length(), utf16(utf8, runs[i + 1]));
      int style = runs[i + 2];
      if (start >= end) continue;
      if ((style & (BOLD | ITALIC)) != 0) {
        int typeface = (style & BOLD) != 0 && (style & ITALIC) != 0 ? Typeface.BOLD_ITALIC : (style & BOLD) != 0 ? Typeface.BOLD : Typeface.ITALIC;
        text.setSpan(new StyleSpan(typeface), start, end, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
      }
      if (runs[i + 3] == 1) text.setSpan(new ForegroundColorSpan(PRIMARY), start, end, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
    }
    return text;
  }

  private static int utf16(byte[] utf8, int byteOffset) {
    int units = 0;
    for (int i = 0; i < byteOffset && i < utf8.length; i++) {
      int b = utf8[i] & 0xff;
      if ((b & 0xc0) != 0x80) units += b >= 0xf0 ? 2 : 1;
    }
    return units;
  }
}
