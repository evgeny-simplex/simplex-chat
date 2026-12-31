#include <jni.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "chat_model.h"
#include "simplex_layout.h"

#define POINT_SCALE_UNROUNDED 0x1p32f

typedef struct {
  SimplexLayoutTree *tree;
  uint32_t *ids;
  uint32_t count;
  JNIEnv *env;
  jobject measurer;
  jmethodID measure;
  jfloatArray out;
  uint32_t errors;
} view_layout;

static SimplexLayoutTextMetrics measure_text(void *ctx, int64_t textId, float maxWidth, SimplexLayoutWidthMode mode, float scale, SimplexLayoutDirection direction) {
  (void)scale;
  (void)direction;
  view_layout *v = ctx;
  JNIEnv *env = v->env;
  SimplexLayoutTextMetrics m = {0, 0, 0, 0, 0, 0, 1, SIMPLEX_LAYOUT_LTR};
  if ((*env)->ExceptionCheck(env)) return m;
  (*env)->CallVoidMethod(env, v->measurer, v->measure, (jint)textId, (jfloat)(isfinite(maxWidth) ? maxWidth : -1), (jint)mode);
  if ((*env)->ExceptionCheck(env)) return m;
  jfloat o[7];
  (*env)->GetFloatArrayRegion(env, v->out, 0, 7, o);
  m = (SimplexLayoutTextMetrics){o[0], o[1], o[2], o[3], o[4], o[5], (int32_t)o[6], SIMPLEX_LAYOUT_LTR};
  return m;
}

static void check(view_layout *v, SimplexLayoutResult r) {
  if (r != SIMPLEX_LAYOUT_OK) v->errors++;
}

static void apply_style(view_layout *v, uint32_t id, const chat_model_view_style_rec *s) {
  SimplexLayoutValue value = {s->unit == CHAT_MODEL_VIEW_U_PERCENT ? SIMPLEX_LAYOUT_PERCENT : s->unit == CHAT_MODEL_VIEW_U_AUTO ? SIMPLEX_LAYOUT_AUTO : SIMPLEX_LAYOUT_POINTS, s->value};
  SimplexLayoutEdge edge = (SimplexLayoutEdge)s->edge;
  switch (s->prop) {
    case CHAT_MODEL_VIEW_S_DIRECTION:
      check(v, simplex_layout_style_enum(v->tree, id, SIMPLEX_LAYOUT_S_FLEX_DIRECTION, (int32_t)s->value));
      break;
    case CHAT_MODEL_VIEW_S_JUSTIFY:
      check(v, simplex_layout_style_enum(v->tree, id, SIMPLEX_LAYOUT_S_JUSTIFY, (int32_t)s->value));
      break;
    case CHAT_MODEL_VIEW_S_ALIGN_ITEMS:
      check(v, simplex_layout_style_enum(v->tree, id, SIMPLEX_LAYOUT_S_ALIGN_ITEMS, (int32_t)s->value));
      break;
    case CHAT_MODEL_VIEW_S_ALIGN_SELF:
      check(v, simplex_layout_style_enum(v->tree, id, SIMPLEX_LAYOUT_S_ALIGN_SELF, (int32_t)s->value));
      break;
    case CHAT_MODEL_VIEW_S_GROW:
      check(v, simplex_layout_style_float(v->tree, id, SIMPLEX_LAYOUT_S_GROW, s->value));
      break;
    case CHAT_MODEL_VIEW_S_SHRINK:
      check(v, simplex_layout_style_float(v->tree, id, SIMPLEX_LAYOUT_S_SHRINK, s->value));
      break;
    case CHAT_MODEL_VIEW_S_WIDTH:
      check(v, simplex_layout_style_value(v->tree, id, SIMPLEX_LAYOUT_S_WIDTH, SIMPLEX_LAYOUT_EDGE_ALL, value));
      break;
    case CHAT_MODEL_VIEW_S_HEIGHT:
      check(v, simplex_layout_style_value(v->tree, id, SIMPLEX_LAYOUT_S_HEIGHT, SIMPLEX_LAYOUT_EDGE_ALL, value));
      break;
    case CHAT_MODEL_VIEW_S_MIN_WIDTH:
      check(v, simplex_layout_style_value(v->tree, id, SIMPLEX_LAYOUT_S_MIN_WIDTH, SIMPLEX_LAYOUT_EDGE_ALL, value));
      break;
    case CHAT_MODEL_VIEW_S_MIN_HEIGHT:
      check(v, simplex_layout_style_value(v->tree, id, SIMPLEX_LAYOUT_S_MIN_HEIGHT, SIMPLEX_LAYOUT_EDGE_ALL, value));
      break;
    case CHAT_MODEL_VIEW_S_MARGIN:
      check(v, simplex_layout_style_value(v->tree, id, SIMPLEX_LAYOUT_S_MARGIN, edge, value));
      break;
    case CHAT_MODEL_VIEW_S_PADDING:
      check(v, simplex_layout_style_value(v->tree, id, SIMPLEX_LAYOUT_S_PADDING, edge, value));
      break;
    case CHAT_MODEL_VIEW_S_GAP:
      check(v, simplex_layout_style_value(v->tree, id, SIMPLEX_LAYOUT_S_GAP, SIMPLEX_LAYOUT_EDGE_ALL, value));
      break;
    case CHAT_MODEL_VIEW_S_TEXT_ROLE:
    case CHAT_MODEL_VIEW_S_MAX_LINES:
      break;
    default:
      v->errors++;
  }
}

static const chat_model_view_rec *record_at(const uint8_t *view, uint32_t off) {
  return (const chat_model_view_rec *)(view + sizeof(chat_model_view) + off);
}

static void build(view_layout *v, const uint8_t *view) {
  const chat_model_view *h = (const chat_model_view *)view;
  simplex_layout_tree_free(v->tree);
  v->tree = simplex_layout_tree_new(measure_text, v, POINT_SCALE_UNROUNDED);
  v->count = 0;
  uint32_t nodes = 0;
  for (uint32_t off = 0; off + sizeof(chat_model_view_rec) <= h->records; off += record_at(view, off)->size) {
    const chat_model_view_rec *r = record_at(view, off);
    if (r->size < sizeof *r) return;
    if (r->op == CHAT_MODEL_VIEW_NODE) nodes++;
  }
  uint32_t *ids = realloc(v->ids, (size_t)(nodes > 0 ? nodes : 1) * 2 * sizeof *ids);
  if (ids == NULL) return;
  v->ids = ids;
  uint32_t *parents = ids + nodes;
  for (uint32_t off = 0; off + sizeof(chat_model_view_rec) <= h->records; off += record_at(view, off)->size) {
    const chat_model_view_rec *r = record_at(view, off);
    switch (r->op) {
      case CHAT_MODEL_VIEW_NODE: {
        const chat_model_view_node_rec *n = (const chat_model_view_node_rec *)r;
        if (r->size < sizeof *n || v->count == nodes) return;
        check(v, n->kind == CHAT_MODEL_VIEW_KIND_TEXT ? simplex_layout_text(v->tree, r->node, r->node) : simplex_layout_box(v->tree, r->node));
        ids[v->count] = r->node;
        parents[v->count] = n->parent;
        v->count++;
        break;
      }
      case CHAT_MODEL_VIEW_STYLE:
        if (r->size < sizeof(chat_model_view_style_rec)) return;
        apply_style(v, r->node, (const chat_model_view_style_rec *)r);
        break;
    }
  }
  uint32_t *kids = malloc((size_t)(v->count > 0 ? v->count : 1) * sizeof *kids);
  if (kids == NULL) return;
  for (uint32_t i = 0; i < v->count; i++) {
    uint32_t n = 0;
    for (uint32_t k = i + 1; k < v->count; k++) {
      if (parents[k] == ids[i]) kids[n++] = ids[k];
    }
    if (n > 0) check(v, simplex_layout_set_children(v->tree, ids[i], kids, (int32_t)n));
  }
  free(kids);
}

JNIEXPORT jlong JNICALL
Java_chat_simplex_common_platform_CoreKt_viewLayoutNew(JNIEnv *env, jclass clazz) {
  (void)env;
  (void)clazz;
  return (jlong)(intptr_t)calloc(1, sizeof(view_layout));
}

JNIEXPORT void JNICALL
Java_chat_simplex_common_platform_CoreKt_viewLayoutFree(JNIEnv *env, jclass clazz, jlong layout) {
  (void)env;
  (void)clazz;
  view_layout *v = (view_layout *)(intptr_t)layout;
  if (v == NULL) return;
  simplex_layout_tree_free(v->tree);
  free(v->ids);
  free(v);
}

JNIEXPORT jfloatArray JNICALL
Java_chat_simplex_common_platform_CoreKt_viewLayout(JNIEnv *env, jclass clazz, jlong layout, jobject view, jboolean rebuild, jfloat width, jobject measurer) {
  (void)clazz;
  view_layout *v = (view_layout *)(intptr_t)layout;
  const uint8_t *bytes = (*env)->GetDirectBufferAddress(env, view);
  jlong capacity = (*env)->GetDirectBufferCapacity(env, view);
  if (v == NULL || bytes == NULL || capacity < (jlong)sizeof(chat_model_view)) return NULL;
  const chat_model_view *h = (const chat_model_view *)bytes;
  if ((jlong)sizeof(chat_model_view) + h->records + h->pool > capacity) return NULL;
  jclass c = (*env)->GetObjectClass(env, measurer);
  v->env = env;
  v->measurer = measurer;
  v->measure = (*env)->GetMethodID(env, c, "measure", "(IFI)V");
  v->out = (jfloatArray)(*env)->GetObjectField(env, measurer, (*env)->GetFieldID(env, c, "out", "[F"));
  (*env)->DeleteLocalRef(env, c);
  if (rebuild || v->tree == NULL) {
    v->errors = 0;
    build(v, bytes);
  }
  jfloatArray frames = NULL;
  if (v->tree != NULL && v->count > 0) {
    check(v, simplex_layout_layout(v->tree, v->ids[0], width, INFINITY, SIMPLEX_LAYOUT_LTR));
    if (!(*env)->ExceptionCheck(env)) {
      frames = (*env)->NewFloatArray(env, (jsize)(4 * v->count + 1));
      jfloat *f = (*env)->GetFloatArrayElements(env, frames, NULL);
      for (uint32_t i = 0; i < v->count; i++) {
        SimplexLayoutFrame frame = {0, 0, 0, 0, 0, 0};
        check(v, simplex_layout_frame(v->tree, v->ids[i], &frame));
        f[4 * i] = frame.x;
        f[4 * i + 1] = frame.y;
        f[4 * i + 2] = frame.width;
        f[4 * i + 3] = frame.height;
      }
      f[4 * v->count] = (jfloat)v->errors;
      (*env)->ReleaseFloatArrayElements(env, frames, f, 0);
    }
  }
  (*env)->DeleteLocalRef(env, v->out);
  v->out = NULL;
  v->measurer = NULL;
  v->env = NULL;
  return frames;
}

JNIEXPORT jint JNICALL
Java_chat_simplex_common_platform_CoreKt_chatModelEvent(JNIEnv *env, jclass clazz, jint type, jlong id, jint op, jint node, jint action) {
  (void)env;
  (void)clazz;
  chat_model_event e = {(uint32_t)type, (uint32_t)op, (int64_t)id, (uint32_t)node, (uint32_t)action};
  return chat_model_event_post(&e);
}
