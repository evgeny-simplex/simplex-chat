#define main records_main
#include "records.c"
#undef main

static bc_tree *build_probe(Scenario *sc, const char *variant) {
  bc_tree *tree = bc_new(measure_node, range_of, sc->count);
  if (tree == NULL) fail("out of memory", "");
  for (int i = 0; i < sc->count; i++) {
    bool fit = strcmp(variant, "boxes") == 0 || (strcmp(variant, "texts") == 0 && sc->nodes[i].text);
    bc_style style = mode_style(sc->nodes[i].style, fit ? MODE_FIT : MODE_CSS);
    if (bc_add(tree, sc->nodes[i].parent, &style, sc->nodes[i].text ? &sc->texts[i] : NULL) != i) fail("order in ", sc->name);
  }
  for (int i = 0; i < sc->count; i++) {
    if (sc->nodes[i].refs != NULL) add_refs(tree, sc, i);
  }
  add_relations(tree, sc);
  return tree;
}

int main(int argc, char **argv) {
  if (argc < 4) {
    fprintf(stderr, "usage: %s <tree> <depth> css|texts|boxes\n", argv[0]);
    return 2;
  }
  Writer w = {NULL, 0, 0, 0};
  const char *kind = argv[1];
  int depth = atoi(argv[2]);
  if (strcmp(kind, "deep") == 0) deep(&w, depth);
  else if (strcmp(kind, "deepgrow") == 0) deep_rows(&w, kind, depth, FREE);
  else if (strcmp(kind, "deepshrink") == 0) deep_rows(&w, kind, depth, -FREE);
  else if (strcmp(kind, "deepalt") == 0) deep_alternating(&w, depth);
  else if (strcmp(kind, "deepgrid") == 0) deep_grid(&w, depth);
  else deep_solve(&w, depth);
  Scenario *list;
  load(w.text, &list);
  Scenario *sc = &list[0];
  bc_tree *tree = build_probe(sc, argv[3]);
  double t0 = now_us();
  bc_result result = bc_layout(tree, 0, sc->width, sc->height, false);
  double ms = (now_us() - t0) / 1000;
  Frame *got = malloc((size_t)sc->count * sizeof *got);
  if (got == NULL) fail("out of memory", "");
  frames(sc, tree, got);
  printf("probe %s %s: %s, %.3f ms, %.2f computations per node, frames %016llx, test hash %016llx\n", sc->name, argv[3], result == BC_OK ? "ok" : "refused", ms, (double)bc_stats_of(tree).computed / sc->count, (unsigned long long)hash_frames(got, sc->count), (unsigned long long)hash_named(sc->name));
  return 0;
}
