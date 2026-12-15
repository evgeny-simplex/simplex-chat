__attribute__((visibility("default"))) float lb_probe(float width, int rtl) {
  return rtl ? -width : width;
}
