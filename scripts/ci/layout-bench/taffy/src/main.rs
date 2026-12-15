use std::collections::HashMap;
use std::fs;
use std::io::Write;
use std::process::exit;
use std::time::Instant;

use taffy::prelude::*;
use taffy::style::Direction;

const ENGINE: &str = "taffy-0.16.1";
const CHAR_WIDTH: f32 = 8.0;
const LINE_HEIGHT: f32 = 20.0;
const EXTRA_WORD: u32 = 5;

#[derive(Default, Clone)]
struct Text {
    paragraphs: Vec<Vec<u32>>,
    max_lines: u32,
    reserve: u32,
    extra: bool,
}

struct Spec {
    parent: i64,
    text: bool,
    props: HashMap<String, String>,
    children: Vec<usize>,
}

struct Scenario {
    name: String,
    width: Option<f32>,
    rows: bool,
    min_zero: bool,
    nodes: Vec<Spec>,
}

#[derive(Clone, Copy)]
enum Mode {
    Undefined,
    Exactly,
    AtMost,
    MinContent,
}

fn fail(message: &str) -> ! {
    eprintln!("{message}");
    exit(2)
}

fn load(path: &str, name: &str) -> Scenario {
    let content = fs::read_to_string(path).unwrap_or_else(|_| fail(&format!("cannot read {path}")));
    let mut found: Option<Scenario> = None;
    for line in content.lines() {
        if line.is_empty() {
            continue;
        }
        let fields: Vec<&str> = line.split(' ').collect();
        if fields[0] == "scenario" {
            if found.is_some() {
                break;
            }
            if fields[1] == name {
                found = Some(Scenario {
                    name: name.to_string(),
                    width: if fields[2] == "max" { None } else { Some(fields[2].parse().unwrap()) },
                    rows: fields[3] == "rows",
                    min_zero: fields[4] == "zero",
                    nodes: Vec::new(),
                });
            }
            continue;
        }
        let Some(sc) = found.as_mut() else { continue };
        let parent: i64 = fields[0].parse().unwrap();
        let mut props = HashMap::new();
        for field in &fields[2..] {
            let (k, v) = field.split_once('=').unwrap();
            props.insert(k.to_string(), v.to_string());
        }
        let index = sc.nodes.len();
        if parent >= 0 {
            sc.nodes[parent as usize].children.push(index);
        }
        sc.nodes.push(Spec { parent, text: fields[1] == "text", props, children: Vec::new() });
    }
    found.unwrap_or_else(|| fail(&format!("no scenario {name}")))
}

fn parse_text(spec: &Spec) -> Text {
    let paragraphs = spec.props["t"]
        .split('/')
        .map(|p| if p.is_empty() { Vec::new() } else { p.split('.').map(|w| w.parse().unwrap()).collect() })
        .collect();
    Text {
        paragraphs,
        max_lines: spec.props.get("lines").map_or(0, |v| v.parse().unwrap()),
        reserve: spec.props.get("res").map_or(0, |v| v.parse().unwrap()),
        extra: false,
    }
}

fn each_word(t: &Text, paragraph: usize, mut f: impl FnMut(u32)) {
    for &w in &t.paragraphs[paragraph] {
        f(w);
    }
    if paragraph + 1 == t.paragraphs.len() {
        if t.extra {
            f(EXTRA_WORD);
        }
        if t.reserve > 0 {
            f(t.reserve);
        }
    }
}

fn lay(t: &Text, bounded: bool, max_width: f32) -> (u32, f32) {
    let mut count = 0u32;
    let mut longest = 0f32;
    let mut emit = |chars: u32| {
        count += 1;
        if t.max_lines == 0 || count <= t.max_lines {
            longest = longest.max(chars as f32 * CHAR_WIDTH);
        }
    };
    for p in 0..t.paragraphs.len() {
        let mut cur: i64 = -1;
        each_word(t, p, |w| {
            let w = w as i64;
            if cur < 0 {
                cur = w;
            } else if !bounded || (cur + 1 + w) as f32 * CHAR_WIDTH <= max_width + 0.01 {
                cur += 1 + w;
            } else {
                emit(cur as u32);
                cur = w;
            }
        });
        emit(if cur < 0 { 0 } else { cur as u32 });
    }
    if t.max_lines > 0 && count > t.max_lines {
        count = t.max_lines;
        if bounded {
            longest = max_width;
        }
    }
    (count, longest)
}

fn longest_word(t: &Text) -> f32 {
    let mut longest = 0u32;
    for p in 0..t.paragraphs.len() {
        each_word(t, p, |w| longest = longest.max(w));
    }
    longest as f32 * CHAR_WIDTH
}

fn measure(t: &Text, mode: Mode, width: f32) -> (f32, f32) {
    match mode {
        Mode::Undefined => {
            let (count, longest) = lay(t, false, 0.0);
            (longest, count as f32 * LINE_HEIGHT)
        }
        Mode::Exactly => {
            let (count, _) = lay(t, true, width);
            (width, count as f32 * LINE_HEIGHT)
        }
        Mode::AtMost => {
            let (count, longest) = lay(t, true, width);
            (longest.min(width), count as f32 * LINE_HEIGHT)
        }
        Mode::MinContent => {
            let w = longest_word(t);
            let (count, _) = lay(t, true, w);
            (w, count as f32 * LINE_HEIGHT)
        }
    }
}

fn measure_taffy(t: &Text, known: Size<Option<f32>>, available: Size<AvailableSpace>) -> Size<f32> {
    let (mode, width) = match (known.width, available.width) {
        (Some(w), _) => (Mode::Exactly, w),
        (None, AvailableSpace::Definite(w)) => (Mode::AtMost, w),
        (None, AvailableSpace::MinContent) => (Mode::MinContent, 0.0),
        (None, AvailableSpace::MaxContent) => (Mode::Undefined, 0.0),
    };
    let (w, h) = measure(t, mode, width);
    Size { width: w, height: known.height.unwrap_or(h) }
}

fn length_value(v: &str) -> (bool, f32) {
    match v.strip_suffix('%') {
        Some(p) => (true, p.parse::<f32>().unwrap() / 100.0),
        None => (false, v.parse().unwrap()),
    }
}

fn dimension(v: Option<&String>) -> Dimension {
    match v.map(String::as_str) {
        None | Some("auto") => Dimension::auto(),
        Some(v) => match length_value(v) {
            (true, p) => Dimension::percent(p),
            (false, l) => Dimension::length(l),
        },
    }
}

fn bound(v: Option<&String>, fallback: LengthPercentageAuto) -> LengthPercentageAuto {
    match v.map(String::as_str) {
        None => fallback,
        Some("auto") => LengthPercentageAuto::auto(),
        Some(v) => match length_value(v) {
            (true, p) => LengthPercentageAuto::percent(p),
            (false, l) => LengthPercentageAuto::length(l),
        },
    }
}

fn align(v: &str) -> AlignItems {
    match v {
        "start" => AlignItems::FLEX_START,
        "center" => AlignItems::CENTER,
        "end" => AlignItems::FLEX_END,
        _ => AlignItems::STRETCH,
    }
}

fn justify(v: &str) -> JustifyContent {
    match v {
        "center" => JustifyContent::CENTER,
        "end" => JustifyContent::FLEX_END,
        "between" => JustifyContent::SPACE_BETWEEN,
        _ => JustifyContent::FLEX_START,
    }
}

fn edges(spec: &Spec, key: &str, rtl: bool) -> Option<Rect<Option<f32>>> {
    let v = spec.props.get(key)?;
    let mut parts: Vec<Option<f32>> = v.split(',').map(|p| if p == "auto" { None } else { Some(p.parse().unwrap()) }).collect();
    if parts.len() == 1 {
        parts = vec![parts[0]; 4];
    }
    let (top, end, bottom, start) = (parts[0], parts[1], parts[2], parts[3]);
    Some(if rtl {
        Rect { left: end, right: start, top, bottom }
    } else {
        Rect { left: start, right: end, top, bottom }
    })
}

fn style(spec: &Spec, rtl: bool, min_zero: bool) -> Style {
    let number = |key: &str, fallback: f32| spec.props.get(key).map_or(fallback, |v| v.parse().unwrap());
    let min_fallback = if min_zero { LengthPercentageAuto::length(0.0) } else { LengthPercentageAuto::auto() };
    let mut s = Style {
        display: Display::Flex,
        direction: if rtl { Direction::Rtl } else { Direction::Ltr },
        position: Position::Relative,
        flex_direction: if spec.props.get("dir").map(String::as_str) == Some("row") {
            FlexDirection::Row
        } else {
            FlexDirection::Column
        },
        flex_grow: number("grow", 0.0),
        flex_shrink: number("shrink", 0.0),
        flex_basis: dimension(spec.props.get("basis")),
        size: Size { width: dimension(spec.props.get("w")), height: dimension(spec.props.get("h")) },
        min_size: Size {
            width: bound(spec.props.get("minw"), min_fallback),
            height: bound(spec.props.get("minh"), min_fallback),
        },
        max_size: Size {
            width: bound(spec.props.get("maxw"), LengthPercentageAuto::auto()),
            height: bound(spec.props.get("maxh"), LengthPercentageAuto::auto()),
        },
        align_items: align(spec.props.get("ai").map_or("stretch", String::as_str)),
        align_self: spec.props.get("as").map(|v| align(v)),
        justify_content: justify(spec.props.get("jc").map_or("start", String::as_str)),
        aspect_ratio: spec.props.get("ar").map(|v| v.parse().unwrap()),
        ..Style::default()
    };
    if let Some(m) = edges(spec, "m", rtl) {
        s.margin = m.map(|v| LengthPercentageAuto::length(v.unwrap_or(0.0)));
    }
    if let Some(p) = edges(spec, "p", rtl) {
        s.padding = p.map(|v| LengthPercentage::length(v.unwrap_or(0.0)));
    }
    if let Some(g) = spec.props.get("gap") {
        let g = LengthPercentage::length(g.parse().unwrap());
        s.gap = Size { width: g, height: g };
    }
    if spec.props.get("pos").map(String::as_str) == Some("abs") {
        s.position = Position::Absolute;
        if let Some(i) = edges(spec, "ins", rtl) {
            s.inset = i.map(|v| v.map_or(LengthPercentageAuto::auto(), LengthPercentageAuto::length));
        }
    }
    s
}

struct Built {
    tree: TaffyTree<Text>,
    root: NodeId,
    ids: Vec<Option<NodeId>>,
}

struct Bench {
    sc: Scenario,
    texts: Vec<Text>,
    rtl: bool,
}

impl Bench {
    fn new(sc: Scenario, rtl: bool) -> Self {
        let texts = sc.nodes.iter().map(|n| if n.text { parse_text(n) } else { Text::default() }).collect();
        Bench { sc, texts, rtl }
    }

    fn node(&self, i: usize, tree: &mut TaffyTree<Text>, ids: &mut [Option<NodeId>]) -> NodeId {
        let spec = &self.sc.nodes[i];
        let s = style(spec, self.rtl, self.sc.min_zero);
        let id = if spec.text {
            tree.new_leaf_with_context(s, self.texts[i].clone()).unwrap()
        } else {
            let children: Vec<NodeId> = spec.children.iter().map(|&c| self.node(c, tree, ids)).collect();
            tree.new_with_children(s, &children).unwrap()
        };
        ids[i] = Some(id);
        id
    }

    fn build(&self, rows: &[usize]) -> Built {
        let mut tree = TaffyTree::new();
        let mut ids = vec![None; self.sc.nodes.len()];
        let children: Vec<NodeId> = rows.iter().map(|&r| self.node(r, &mut tree, &mut ids)).collect();
        let s = style(&self.sc.nodes[0], self.rtl, self.sc.min_zero);
        let root = tree.new_with_children(s, &children).unwrap();
        ids[0] = Some(root);
        Built { tree, root, ids }
    }

    fn build_all(&self) -> Built {
        self.build(&self.sc.nodes[0].children)
    }

    fn layout(&self, built: &mut Built) -> u64 {
        let mut calls = 0u64;
        let available = Size {
            width: self.sc.width.map_or(AvailableSpace::MaxContent, AvailableSpace::Definite),
            height: AvailableSpace::MaxContent,
        };
        built
            .tree
            .compute_layout_with_measure(built.root, available, |inputs, _id, context, style| {
                taffy::compute_leaf_layout(inputs, style, |_, _| 0.0, |known, available| match context {
                    None => Size::ZERO,
                    Some(t) => {
                        calls += 1;
                        measure_taffy(t, known, available)
                    }
                })
            })
            .unwrap();
        calls
    }
}

fn rank(mut v: Vec<f64>, p: f64) -> f64 {
    v.sort_by(|a, b| a.partial_cmp(b).unwrap());
    let i = (p * v.len() as f64).ceil() as usize;
    v[if i == 0 { 0 } else { i - 1 }]
}

fn micros(a: Instant, b: Instant) -> f64 {
    (b - a).as_nanos() as f64 / 1000.0
}

fn frames(b: &Bench, built: &Built) -> Vec<[i64; 4]> {
    let mut abs = vec![(0f32, 0f32); b.sc.nodes.len()];
    let mut out = vec![[0i64; 4]; b.sc.nodes.len()];
    for i in 0..b.sc.nodes.len() {
        let layout = built.tree.layout(built.ids[i].unwrap()).unwrap();
        let mut x = layout.location.x;
        let mut y = layout.location.y;
        let parent = b.sc.nodes[i].parent;
        if parent >= 0 {
            x += abs[parent as usize].0;
            y += abs[parent as usize].1;
        }
        abs[i] = (x, y);
        out[i] = [x.round() as i64, y.round() as i64, layout.size.width.round() as i64, layout.size.height.round() as i64];
    }
    out
}

fn hash_frames(fs: &[[i64; 4]]) -> u64 {
    let mut h: u64 = 14695981039346656037;
    for f in fs {
        for &v in f {
            let bits = v as i32 as u32;
            for i in 0..4 {
                h ^= ((bits >> (8 * i)) & 0xff) as u64;
                h = h.wrapping_mul(1099511628211);
            }
        }
    }
    h
}

fn head(measure: &str, b: &Bench) -> String {
    format!(
        "{{\"engine\":\"{ENGINE}\",\"scenario\":\"{}\",\"dir\":\"{}\",\"measure\":\"{measure}\"",
        b.sc.name,
        if b.rtl { "rtl" } else { "ltr" }
    )
}

fn emit(line: String) {
    let mut out = std::io::stdout().lock();
    writeln!(out, "{line}").unwrap();
    out.flush().unwrap();
}

fn open(b: &Bench, frames_dir: Option<&str>) {
    let mut builds = Vec::new();
    let mut layouts = Vec::new();
    let mut calls = 0;
    let mut first = Vec::new();
    let mut spent = 0.0;
    while layouts.is_empty() || (spent < 2e6 && layouts.len() < 31) {
        let t0 = Instant::now();
        let mut built = b.build_all();
        let t1 = Instant::now();
        let c = b.layout(&mut built);
        let t2 = Instant::now();
        if layouts.is_empty() {
            calls = c;
            first = frames(b, &built);
        }
        builds.push(micros(t0, t1));
        layouts.push(micros(t1, t2));
        spent += micros(t0, t2);
        drop(built);
    }
    let n = layouts.len();
    emit(format!(
        "{},\"n\":{n},\"nodes\":{},\"layout_p50_us\":{:.3},\"layout_p90_us\":{:.3},\"layout_min_us\":{:.3},\"build_p50_us\":{:.3},\"calls\":{calls},\"hash\":\"{:016x}\"}}",
        head(if b.sc.rows { "open" } else { "whole" }, b),
        b.sc.nodes.len(),
        rank(layouts.clone(), 0.5),
        rank(layouts.clone(), 0.9),
        rank(layouts, 0.0),
        rank(builds, 0.5),
        hash_frames(&first)
    ));
    if let Some(dir) = frames_dir {
        let path = format!("{dir}/{ENGINE}.{}.{}.frames", b.sc.name, if b.rtl { "rtl" } else { "ltr" });
        let text: String = first.iter().map(|f| format!("{} {} {} {}\n", f[0], f[1], f[2], f[3])).collect();
        fs::write(&path, text).unwrap_or_else(|_| fail(&format!("cannot write {path}")));
    }
}

fn rows(b: &Bench) {
    let mut times = Vec::new();
    for &r in &b.sc.nodes[0].children {
        let mut best = 0.0;
        for k in 0..3 {
            let mut built = b.build(&[r]);
            let t0 = Instant::now();
            b.layout(&mut built);
            let t1 = Instant::now();
            let t = micros(t0, t1);
            best = if k == 0 { t } else { f64::min(best, t) };
        }
        times.push(best);
    }
    emit(format!(
        "{},\"n\":{},\"p50_us\":{:.3},\"p90_us\":{:.3},\"max_us\":{:.3}}}",
        head("rows", b),
        times.len(),
        rank(times.clone(), 0.5),
        rank(times.clone(), 0.9),
        rank(times, 1.0)
    ));
}

fn toggle(built: &mut Built, i: usize) {
    let id = built.ids[i].unwrap();
    let t = built.tree.get_node_context_mut(id).unwrap();
    t.extra = !t.extra;
    built.tree.mark_dirty(id).unwrap();
}

fn change(b: &Bench) {
    let targets: Vec<usize> =
        (0..b.sc.nodes.len()).filter(|&i| b.sc.nodes[i].text && b.sc.nodes[i].props.contains_key("chg")).collect();
    let k = targets.len().min(100);
    if k == 0 {
        return;
    }
    let mut built = b.build_all();
    b.layout(&mut built);
    let mut times = Vec::new();
    let mut calls = Vec::new();
    for j in 0..k {
        let i = targets[j * targets.len() / k];
        toggle(&mut built, i);
        let t0 = Instant::now();
        let c = b.layout(&mut built);
        let t1 = Instant::now();
        times.push(micros(t0, t1));
        calls.push(c as f64);
        toggle(&mut built, i);
        b.layout(&mut built);
    }
    emit(format!(
        "{},\"n\":{},\"p50_us\":{:.3},\"p90_us\":{:.3},\"max_us\":{:.3},\"calls_p50\":{:.0},\"calls_max\":{:.0}}}",
        head("change", b),
        times.len(),
        rank(times.clone(), 0.5),
        rank(times.clone(), 0.9),
        rank(times, 1.0),
        rank(calls.clone(), 0.5),
        rank(calls, 1.0)
    ));
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.len() < 3 || args.len() > 4 {
        fail("usage: taffy-bench <scenarios> <scenario> ltr|rtl [frames dir]");
    }
    let b = Bench::new(load(&args[0], &args[1]), args[2] == "rtl");
    open(&b, args.get(3).map(String::as_str));
    if b.sc.rows {
        rows(&b);
        change(&b);
    }
}
