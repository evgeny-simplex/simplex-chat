import { readFileSync } from "node:fs";
import { join } from "node:path";

const [fixturesDir, resultsDir] = process.argv.slice(2);
const clusters = {
  wrap: [
    "align_content_not_stretch_with_align_items_stretch", "align_content_start_wrapped_negative_space",
    "align_content_stretch_row", "align_content_stretch_row_with_children", "align_content_stretch_row_with_fixed_height",
    "align_content_stretch_row_with_flex", "align_content_stretch_row_with_flex_no_shrink", "align_content_stretch_row_with_margin",
    "align_content_stretch_row_with_max_height", "align_content_stretch_row_with_min_height", "align_content_stretch_row_with_padding",
    "align_content_stretch_row_wrap", "align_items_center_with_height_with_padding_border_with_wrap",
    "align_items_center_with_max_height_with_padding_border", "align_items_center_with_min_height_with_align_content_flex_start_with_wrap",
    "align_items_center_with_min_height_with_padding_border", "flex_column_stretch_margin_x_exceeds_container_width",
    "flex_wrap_direction_rtl", "multiline_min_max_5", "multiline_min_max_8", "multiline_min_max_12", "multiline_min_max_13",
    "multiline_min_max_14", "wrap_row_align_items_center", "wrap_row_align_items_flex_end", "wrap_row_max_width_indefinite_width",
    "wrapped_row_within_align_items_center", "wrapped_row_within_align_items_flex_end", "wrapped_row_within_align_items_flex_start",
  ],
  ratio: [
    "absolute_aspect_ratio_fill_max_width", "absolute_aspect_ratio_fill_min_height", "absolute_aspect_ratio_fill_min_width",
    "aspect_ratio_flex_column_fill_max_width", "aspect_ratio_flex_column_fill_min_height", "aspect_ratio_flex_column_fill_min_width",
    "aspect_ratio_flex_row_fill_max_width", "aspect_ratio_flex_row_fill_min_height",
  ],
  percent: [
    "absolute_correct_cross_child_size_with_percentage", "percentage_container_in_wrapping_container",
    "flex_percent_propagates_through_nested_flex_container", "bevy_issue_7976_3_level", "bevy_issue_7976_4_level",
  ],
  border: ["absolute_layout_within_border"],
  rounding: ["rounding_fractial_input_6", "rounding_fractial_input_7", "rounding_fractial_input_8"],
  intrinsic: [
    "align_items_center_child_without_margin_bigger_than_parent", "align_items_flex_end_child_without_margin_bigger_than_parent",
    "padding_border_overrides_size_flex_basis_0_growable", "do_not_clamp_height_of_absolute_node_to_height_of_its_overflow_hidden_parent",
  ],
};
const tests = readFileSync(join(fixturesDir, "tests.jsonl"), "utf8").trim().split("\n").map((l) => JSON.parse(l));
const pass = new Map();
for (const line of readFileSync(join(resultsDir, "results-f1-css.jsonl"), "utf8").split("\n")) {
  if (line.startsWith("{")) {
    const r = JSON.parse(line);
    pass.set(r.id, r.pass);
  }
}
let total = 0;
for (const [name, fixtures] of Object.entries(clusters)) {
  const ts = tests.filter((t) => t.group === "flex" && fixtures.includes(t.fixture) && !t.missing.length && !pass.get(t.id));
  const missingFixtures = fixtures.filter((f) => !tests.some((t) => t.fixture === f));
  total += ts.length;
  console.log(`${name}: ${fixtures.length} fixtures, ${ts.length} failing tests${missingFixtures.length ? `, unknown ${missingFixtures.join(",")}` : ""}`);
}
console.log(`total ${total}`);
