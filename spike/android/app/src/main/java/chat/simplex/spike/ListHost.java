package chat.simplex.spike;

import android.content.Context;
import android.view.ViewGroup;

final class ListHost extends ViewGroup {
  int contentHeight;

  ListHost(Context context) {
    super(context);
  }

  @Override
  protected void onMeasure(int widthSpec, int heightSpec) {
    int width = MeasureSpec.getSize(widthSpec);
    setMeasuredDimension(width, contentHeight);
    for (int i = 0; i < getChildCount(); i++) {
      RowView v = (RowView) getChildAt(i);
      v.measure(MeasureSpec.makeMeasureSpec(width, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(v.hpx, MeasureSpec.EXACTLY));
    }
  }

  @Override
  protected void onLayout(boolean changed, int l, int t, int r, int b) {
    for (int i = 0; i < getChildCount(); i++) {
      RowView v = (RowView) getChildAt(i);
      v.layout(0, v.ypx, r - l, v.ypx + v.hpx);
    }
  }

  void attach(RowView v) {
    addViewInLayout(v, -1, generateDefaultLayoutParams(), true);
  }

  void detach(RowView v) {
    removeViewInLayout(v);
  }
}
