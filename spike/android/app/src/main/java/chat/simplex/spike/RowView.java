package chat.simplex.spike;

import android.content.Context;
import android.content.res.TypedArray;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.text.TextUtils;
import android.view.View;
import android.view.ViewGroup;
import android.view.accessibility.AccessibilityNodeInfo;
import android.widget.TextView;

final class RowView extends ViewGroup {
  static final int[] ACTION_IDS = {0x7f0a0001, 0x7f0a0002, 0x7f0a0003};
  static final String[] ACTION_NAMES = {"Pin", "Mark read", "Delete"};

  final Mount mount;
  final long shape;
  final int[] lx, ly, lr, lb;
  final LayoutSide.TextOut[] bound;
  int node, actions, ypx, hpx;

  RowView(Context context, Mount mount, long shape, boolean[] texts, int n) {
    super(context);
    this.mount = mount;
    this.shape = shape;
    lx = new int[n];
    ly = new int[n];
    lr = new int[n];
    lb = new int[n];
    bound = new LayoutSide.TextOut[n];
    for (int j = 0; j < n; j++) {
      View child;
      if (texts[j]) {
        TextView tv = new TextView(context);
        tv.setEllipsize(TextUtils.TruncateAt.END);
        tv.setIncludeFontPadding(true);
        child = tv;
      } else {
        child = new View(context);
        child.setBackground(new GradientDrawable());
      }
      child.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
      addView(child);
    }
    TypedArray a = context.obtainStyledAttributes(new int[] {android.R.attr.selectableItemBackground});
    setBackground(a.getDrawable(0));
    a.recycle();
    setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);
    setFocusable(true);
    setClickable(true);
  }

  @Override
  protected void onMeasure(int widthSpec, int heightSpec) {
    setMeasuredDimension(MeasureSpec.getSize(widthSpec), MeasureSpec.getSize(heightSpec));
    for (int j = 0; j < getChildCount(); j++) {
      getChildAt(j).measure(MeasureSpec.makeMeasureSpec(lr[j] - lx[j], MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(lb[j] - ly[j], MeasureSpec.EXACTLY));
    }
  }

  @Override
  protected void onLayout(boolean changed, int l, int t, int r, int b) {
    for (int j = 0; j < getChildCount(); j++) getChildAt(j).layout(lx[j], ly[j], lr[j], lb[j]);
  }

  @Override
  public CharSequence getAccessibilityClassName() {
    return "android.widget.Button";
  }

  @Override
  public void onInitializeAccessibilityNodeInfo(AccessibilityNodeInfo info) {
    super.onInitializeAccessibilityNodeInfo(info);
    for (int k = 0; k < ACTION_IDS.length; k++) {
      if ((actions & (1 << k)) != 0) info.addAction(new AccessibilityNodeInfo.AccessibilityAction(ACTION_IDS[k], ACTION_NAMES[k]));
    }
  }

  @Override
  public boolean performAccessibilityAction(int action, Bundle arguments) {
    for (int k = 0; k < ACTION_IDS.length; k++) {
      if (action == ACTION_IDS[k] && (actions & (1 << k)) != 0) {
        mount.input(this, Native.EV_ACTION, 1 << k, "accessibility action " + ACTION_NAMES[k]);
        return true;
      }
    }
    return super.performAccessibilityAction(action, arguments);
  }
}
