#include <cmath>

#include <yoga/Yoga.h>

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
  YGNodeStyleSetFlexDirection(root, YGFlexDirectionColumn);
  YGNodeStyleSetAlignItems(root, YGAlignStretch);
  YGNodeRef row = YGNodeNewWithConfig(config);
  YGNodeStyleSetFlexDirection(row, YGFlexDirectionRow);
  YGNodeStyleSetJustifyContent(row, YGJustifySpaceBetween);
  YGNodeStyleSetPadding(row, YGEdgeStart, 8);
  YGNodeStyleSetGap(row, YGGutterAll, 4);
  YGNodeInsertChild(root, row, 0);
  YGNodeRef image = YGNodeNewWithConfig(config);
  YGNodeStyleSetWidthPercent(image, 30);
  YGNodeStyleSetAspectRatio(image, 1.5f);
  YGNodeStyleSetMargin(image, YGEdgeEnd, 4);
  YGNodeInsertChild(row, image, 0);
  YGNodeRef text = YGNodeNewWithConfig(config);
  YGNodeStyleSetFlexGrow(text, 1);
  YGNodeStyleSetFlexShrink(text, 1);
  YGNodeStyleSetFlexBasis(text, 0);
  YGNodeStyleSetMinWidth(text, 0);
  YGNodeStyleSetMaxWidthPercent(text, 84);
  YGNodeStyleSetAlignSelf(text, YGAlignFlexStart);
  YGNodeSetMeasureFunc(text, measure);
  YGNodeInsertChild(row, text, 1);
  YGNodeRef meta = YGNodeNewWithConfig(config);
  YGNodeStyleSetPositionType(meta, YGPositionTypeAbsolute);
  YGNodeStyleSetPosition(meta, YGEdgeEnd, 10);
  YGNodeStyleSetPosition(meta, YGEdgeBottom, 6);
  YGNodeStyleSetHeight(meta, 16);
  YGNodeInsertChild(row, meta, 2);
  YGNodeCalculateLayout(root, width, NAN, rtl ? YGDirectionRTL : YGDirectionLTR);
  YGNodeMarkDirty(text);
  YGNodeCalculateLayout(root, width, NAN, rtl ? YGDirectionRTL : YGDirectionLTR);
  float result = YGNodeLayoutGetHeight(root) + YGNodeLayoutGetLeft(text);
  YGNodeFreeRecursive(root);
  YGConfigFree(config);
  return result;
}
