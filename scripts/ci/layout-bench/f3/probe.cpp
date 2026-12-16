#include <cmath>

#include <yoga/Yoga.h>

#include "solver.h"

namespace {

YGSize measure(YGNodeConstRef, float width, YGMeasureMode mode, float, YGMeasureMode) {
  return {mode == YGMeasureModeUndefined ? 120.0f : width, 20.0f};
}

} // namespace

extern "C" __attribute__((visibility("default"))) float lb_probe(float width, int rtl) {
  YGConfigRef config = YGConfigNew();
  YGConfigSetPointScaleFactor(config, 1.0f);
  YGNodeRef root = YGNodeNewWithConfig(config);
  YGNodeStyleSetWidth(root, width);
  YGNodeRef row = YGNodeNewWithConfig(config);
  YGNodeStyleSetFlexDirection(row, YGFlexDirectionRow);
  YGNodeStyleSetFlexWrap(row, YGWrapWrap);
  YGNodeStyleSetJustifyContent(row, YGJustifySpaceBetween);
  YGNodeStyleSetGap(row, YGGutterAll, 4);
  YGNodeInsertChild(root, row, 0);
  YGNodeRef text = YGNodeNewWithConfig(config);
  YGNodeStyleSetFlexGrow(text, 1);
  YGNodeStyleSetFlexShrink(text, 1);
  YGNodeStyleSetMaxWidthPercent(text, 84);
  YGNodeSetMeasureFunc(text, measure);
  YGNodeInsertChild(row, text, 0);
  YGNodeRef meta = YGNodeNewWithConfig(config);
  YGNodeStyleSetPositionType(meta, YGPositionTypeAbsolute);
  YGNodeStyleSetPosition(meta, YGEdgeEnd, 10);
  YGNodeStyleSetHeight(meta, 16);
  YGNodeInsertChild(row, meta, 1);
  YGNodeRef grid = YGNodeNewWithConfig(config);
  YGNodeStyleSetDisplay(grid, YGDisplayGrid);
  YGNodeStyleSetGridTemplateColumnsCount(grid, 2);
  YGNodeStyleSetGridTemplateColumn(grid, 0, YGGridTrackTypeMaxContent, 0);
  YGNodeStyleSetGridTemplateColumn(grid, 1, YGGridTrackTypeFr, 1);
  YGNodeInsertChild(root, grid, 1);
  YGNodeRef cell = YGNodeNewWithConfig(config);
  YGNodeSetMeasureFunc(cell, measure);
  YGNodeStyleSetGridColumnStart(cell, 2);
  YGNodeStyleSetGridColumnEnd(cell, 3);
  YGNodeInsertChild(grid, cell, 0);
  YGNodeCalculateLayout(root, width, NAN, rtl ? YGDirectionRTL : YGDirectionLTR);
  YGNodeMarkDirty(text);
  YGNodeCalculateLayout(root, width, NAN, rtl ? YGDirectionRTL : YGDirectionLTR);
  sv_solver *s = sv_new(4);
  int a = sv_var(s), b = sv_var(s);
  int vars[2] = {b, a};
  double coefs[2] = {1, -1};
  sv_add(s, 2, vars, coefs, -8, 1, SV_REQUIRED);
  sv_edit(s, a, SV_STRONG);
  sv_suggest(s, a, YGNodeLayoutGetWidth(text));
  sv_update(s);
  float result = YGNodeLayoutGetHeight(root) + YGNodeLayoutGetLeft(text) + static_cast<float>(sv_value(s, b));
  sv_free(s);
  YGNodeFreeRecursive(root);
  YGConfigFree(config);
  return result;
}
