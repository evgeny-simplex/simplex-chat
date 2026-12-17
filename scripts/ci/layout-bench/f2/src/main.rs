use std::collections::HashMap;
use std::fs;
use std::io::Write;
use std::process::exit;
use std::sync::atomic::Ordering;
use std::time::{Duration, Instant};

use f2::{
    Anchor, AnchorX, CALLS, COMPUTED, Cond, Engine, Item, Kind, MEASURED, Measurer, Metrics, Mode, Op, Operand, Prop, Ref,
    RefTerm, Rel, RelTerm, SOLVER_NS, SOLVES, Side, Var,
};
use kasuari::{Constraint, Expression, RelationalOperator, Solver, Strength, Term, Variable};
use taffy::style_helpers::{fr, length, line, max_content};
use taffy::{
    AlignItems, Dimension, Direction, Display, FlexDirection, FlexWrap, GridPlacement, GridTemplateComponent, JustifyContent,
    LengthPercentage, LengthPercentageAuto, Line, Position, Rect, Size, Style,
};

const CHAR_WIDTH: f32 = 8.0;
const LINE_HEIGHT: f32 = 20.0;
const BASELINE: f32 = 15.0;
const EXTRA_WORD: u32 = 5;

#[derive(Clone, Copy)]
struct Span {
    low: f32,
    high: f32,
    unwrapped: bool,
    count: u32,
    visible: f32,
    truncated: bool,
}

#[derive(Default, Clone)]
struct TextData {
    paragraphs: Vec<Vec<u32>>,
    max_lines: u32,
    reserve: u32,
    extra: bool,
    rtl: bool,
    memo: Vec<(Mode, f32, Metrics)>,
    spans: Vec<Span>,
}

impl TextData {
    fn forget(&mut self) {
        self.memo.clear();
        self.spans.clear();
    }
}

struct Lines {
    count: u32,
    longest: f32,
    visible: f32,
    last: f32,
    truncated: bool,
    wrapped: bool,
}

#[derive(Default)]
struct Options {
    cost_us: f64,
    memo: bool,
    line_memo: bool,
}

#[derive(Clone)]
struct FixedMeasurer {
    texts: Vec<Option<TextData>>,
    cost_us: f64,
    memo: bool,
    line_memo: bool,
}

fn each_word(t: &TextData, paragraph: usize, mut f: impl FnMut(u32)) {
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

fn lay(t: &TextData, bounded: bool, max_width: f32, scale: f32) -> Lines {
    let cw = CHAR_WIDTH * scale;
    let mut count = 0u32;
    let mut longest = 0f32;
    let mut last = 0f32;
    let mut emit = |chars: u32| {
        count += 1;
        if t.max_lines == 0 || count <= t.max_lines {
            longest = longest.max(chars as f32 * cw);
            last = chars as f32 * cw;
        }
    };
    for p in 0..t.paragraphs.len() {
        let mut cur: i64 = -1;
        each_word(t, p, |w| {
            let w = w as i64;
            if cur < 0 {
                cur = w;
            } else if !bounded || (cur + 1 + w) as f32 * cw <= max_width + 0.01 {
                cur += 1 + w;
            } else {
                emit(cur as u32);
                cur = w;
            }
        });
        emit(if cur < 0 { 0 } else { cur as u32 });
    }
    let wrapped = count as usize > t.paragraphs.len();
    let truncated = t.max_lines > 0 && count > t.max_lines;
    let mut l = Lines { count, longest, visible: longest, last, truncated, wrapped };
    if truncated {
        l.count = t.max_lines;
        if bounded {
            l.longest = max_width;
            l.last = l.last.min(max_width);
        }
    }
    l
}

fn longest_word(t: &TextData) -> f32 {
    let mut longest = 0u32;
    for p in 0..t.paragraphs.len() {
        each_word(t, p, |w| longest = longest.max(w));
    }
    longest as f32 * CHAR_WIDTH
}

fn metrics_of(t: &TextData, width: f32, lines: u32, longest: f32, last: f32, scale: f32) -> Metrics {
    Metrics {
        width,
        height: lines as f32 * LINE_HEIGHT * scale,
        first_baseline: BASELINE * scale,
        last_baseline: BASELINE * scale + LINE_HEIGHT * scale * (lines.max(1) - 1) as f32,
        last_line_end: last,
        longest_line: longest,
        lines,
        rtl: t.rtl,
    }
}

fn line_box(t: &TextData, mode: Mode, width: f32, scale: f32) -> Metrics {
    match mode {
        Mode::MinContent => {
            let w = longest_word(t) * scale;
            let l = lay(t, true, w, scale);
            metrics_of(t, w, l.count, l.visible, l.last, scale)
        }
        _ => {
            let l = lay(t, mode != Mode::Undefined, width, scale);
            let w = match mode {
                Mode::Undefined => l.longest,
                Mode::Exactly => width,
                _ => l.longest.min(width),
            };
            metrics_of(t, w, l.count, l.visible, l.last, scale)
        }
    }
}

fn spend(us: f64) {
    if us <= 0.0 {
        return;
    }
    let end = Instant::now() + Duration::from_nanos((us * 1000.0) as u64);
    while Instant::now() < end {}
}

fn from_span(t: &TextData, s: &Span, mode: Mode, width: f32) -> Metrics {
    let w = match mode {
        Mode::Undefined => s.visible,
        Mode::Exactly => width,
        _ => {
            if s.truncated {
                width
            } else {
                s.visible.min(width)
            }
        }
    };
    metrics_of(t, w, s.count, s.visible, 0.0, 1.0)
}

impl Measurer for FixedMeasurer {
    fn measure(&mut self, text: usize, mode: Mode, width: f32, scale: f32) -> Metrics {
        CALLS.fetch_add(1, Ordering::Relaxed);
        let cost = self.cost_us;
        let (memo, line_memo) = (self.memo, self.line_memo);
        let t = self.texts[text].as_mut().expect("text node");
        if scale == 1.0 && line_memo && mode != Mode::MinContent {
            let serves = |s: &Span| match mode {
                Mode::Undefined => s.high.is_infinite() || s.unwrapped,
                _ => s.low <= width + 0.01 && width <= s.high,
            };
            if let Some(s) = t.spans.iter().find(|&s| serves(s)) {
                return from_span(t, s, mode, width);
            }
            MEASURED.fetch_add(1, Ordering::Relaxed);
            spend(cost);
            let bounded = mode != Mode::Undefined;
            let l = lay(t, bounded, width, 1.0);
            let s = Span {
                low: l.visible,
                high: if bounded { width } else { f32::INFINITY },
                unwrapped: !l.wrapped,
                count: l.count,
                visible: l.visible,
                truncated: l.truncated,
            };
            t.spans.push(s);
            return from_span(t, &s, mode, width);
        }
        if scale == 1.0 && memo {
            let width_free = matches!(mode, Mode::Undefined | Mode::MinContent);
            if let Some(&(_, _, result)) = t.memo.iter().find(|m| m.0 == mode && (width_free || m.1 == width)) {
                return result;
            }
        }
        MEASURED.fetch_add(1, Ordering::Relaxed);
        spend(cost);
        let result = line_box(t, mode, width, scale);
        if scale == 1.0 && memo {
            t.memo.push((mode, width, result));
        }
        result
    }

    fn range(&self, text: usize, width: f32, scale: f32, from: usize, to: usize) -> [f32; 4] {
        let t = self.texts[text].as_ref().expect("text node");
        let (cw, lh) = (CHAR_WIDTH * scale, LINE_HEIGHT * scale);
        let bounded = width.is_finite();
        let (mut line, mut index, mut start, mut end, mut start_line) = (0u32, 0usize, 0u32, 0u32, 0u32);
        for p in 0..t.paragraphs.len() {
            let mut cur: i64 = -1;
            each_word(t, p, |w| {
                let at;
                if cur < 0 {
                    at = 0;
                    cur = w as i64;
                } else if !bounded || (cur + 1 + w as i64) as f32 * cw <= width + 0.01 {
                    at = cur + 1;
                    cur += 1 + w as i64;
                } else {
                    line += 1;
                    at = 0;
                    cur = w as i64;
                }
                if index == from {
                    start = at as u32;
                    start_line = line;
                }
                if index == to {
                    end = at as u32 + w;
                }
                index += 1;
            });
            line += 1;
        }
        [start as f32 * cw, start_line as f32 * lh, (end - start) as f32 * cw, lh]
    }
}

fn fail(message: &str) -> ! {
    eprintln!("{message}");
    exit(2)
}

struct Spec {
    parent: i64,
    text: bool,
    props: HashMap<String, String>,
    children: Vec<usize>,
}

#[derive(PartialEq)]
enum ScenarioMode {
    Rows,
    Whole,
    Record,
}

struct Scenario {
    name: String,
    width: Option<f32>,
    height: Option<f32>,
    mode: ScenarioMode,
    min_zero: bool,
    nodes: Vec<Spec>,
    rels: Vec<(usize, String)>,
    safe_bottom: f32,
}

fn load(path: &str, name: &str) -> Scenario {
    let content = fs::read_to_string(path).unwrap_or_else(|_| fail(&format!("cannot read {path}")));
    let mut found: Option<Scenario> = None;
    for line in content.lines() {
        let line = line.trim_end_matches('\r');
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
                    height: fields.get(5).filter(|h| **h != "max").map(|h| h.parse().unwrap()),
                    mode: match fields[3] {
                        "rows" => ScenarioMode::Rows,
                        "record" => ScenarioMode::Record,
                        _ => ScenarioMode::Whole,
                    },
                    min_zero: fields.get(4) == Some(&"zero"),
                    nodes: Vec::new(),
                    rels: Vec::new(),
                    safe_bottom: 0.0,
                });
            }
            continue;
        }
        let Some(sc) = found.as_mut() else { continue };
        match fields[0] {
            "expect" | "expect-rtl" => continue,
            "env" => {
                if fields.len() == 3 && fields[1] == "sb" {
                    sc.safe_bottom = fields[2].parse().unwrap();
                }
                continue;
            }
            "rel" => {
                let container: usize = fields[1].parse().unwrap();
                sc.rels.push((container, fields[2..].join(" ")));
                continue;
            }
            _ => {}
        }
        if fields[0].starts_with('#') {
            continue;
        }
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

fn parse_text(spec: &Spec) -> TextData {
    let paragraphs = spec.props["t"]
        .split('/')
        .map(|p| if p.is_empty() { Vec::new() } else { p.split('.').map(|w| w.parse().unwrap()).collect() })
        .collect();
    TextData {
        paragraphs,
        max_lines: spec.props.get("lines").map_or(0, |v| v.parse().unwrap()),
        reserve: spec.props.get("res").map_or(0, |v| v.parse().unwrap()),
        rtl: spec.props.get("tdir").map(String::as_str) == Some("rtl"),
        ..TextData::default()
    }
}

enum Len {
    Auto,
    Points(f32),
    Percent(f32, f32),
}

fn parse_len(v: &str) -> Len {
    if v == "auto" || v == "fit" {
        return Len::Auto;
    }
    match v.split_once('%') {
        Some((p, rest)) => Len::Percent(p.parse::<f32>().unwrap() / 100.0, if rest.is_empty() { 0.0 } else { rest.parse().unwrap() }),
        None => Len::Points(v.parse().unwrap()),
    }
}

fn dimension(v: Option<&String>) -> Dimension {
    match v.map(|s| parse_len(s)) {
        Some(Len::Points(l)) => Dimension::length(l),
        Some(Len::Percent(p, o)) if o == 0.0 => Dimension::percent(p),
        _ => Dimension::auto(),
    }
}

fn bound(v: Option<&String>, fallback: LengthPercentageAuto) -> LengthPercentageAuto {
    match v.map(|s| parse_len(s)) {
        None => fallback,
        Some(Len::Points(l)) => LengthPercentageAuto::length(l),
        Some(Len::Percent(p, o)) if o == 0.0 => LengthPercentageAuto::percent(p),
        Some(_) => LengthPercentageAuto::auto(),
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

fn edge_values(spec: &Spec, key: &str) -> [Option<f32>; 4] {
    let Some(v) = spec.props.get(key) else { return [None; 4] };
    let mut parts: Vec<Option<f32>> = v.split(',').map(|p| if p == "auto" { None } else { Some(p.parse().unwrap()) }).collect();
    if parts.len() == 1 {
        parts = vec![parts[0]; 4];
    }
    [parts[3], parts[0], parts[1], parts[2]]
}

fn by_direction(e: [Option<f32>; 4], rtl: bool) -> Rect<Option<f32>> {
    let (start, top, end, bottom) = (e[0], e[1], e[2], e[3]);
    if rtl { Rect { left: end, right: start, top, bottom } } else { Rect { left: start, right: end, top, bottom } }
}

fn style(spec: &Spec, rtl: bool, min_zero: bool) -> Style {
    let number = |key: &str, fallback: f32| spec.props.get(key).map_or(fallback, |v| v.parse().unwrap());
    let min_fallback = if min_zero { LengthPercentageAuto::length(0.0) } else { LengthPercentageAuto::auto() };
    let ratio = spec.props.get("ar").map(|v| {
        let r: f32 = v.parse().unwrap();
        let cap = number("armax", 0.0);
        if cap > 0.0 { r.max(1.0 / cap) } else { r }
    });
    let mut s = Style {
        display: Display::Flex,
        direction: if rtl { Direction::Rtl } else { Direction::Ltr },
        position: Position::Relative,
        flex_direction: if spec.props.get("dir").map(String::as_str) == Some("row") { FlexDirection::Row } else { FlexDirection::Column },
        flex_grow: number("grow", 0.0),
        flex_shrink: number("shrink", 0.0),
        flex_basis: dimension(spec.props.get("basis")),
        size: Size { width: dimension(spec.props.get("w")), height: dimension(spec.props.get("h")) },
        min_size: Size { width: bound(spec.props.get("minw"), min_fallback), height: bound(spec.props.get("minh"), min_fallback) },
        max_size: Size {
            width: bound(spec.props.get("maxw"), LengthPercentageAuto::auto()),
            height: bound(spec.props.get("maxh"), LengthPercentageAuto::auto()),
        },
        align_items: align(spec.props.get("ai").map_or("stretch", String::as_str)),
        align_self: spec.props.get("as").map(|v| align(v)),
        justify_content: justify(spec.props.get("jc").map_or("start", String::as_str)),
        justify_items: AlignItems::STRETCH,
        aspect_ratio: ratio,
        ..Style::DEFAULT
    };
    s.margin = by_direction(edge_values(spec, "m"), rtl).map(|v| LengthPercentageAuto::length(v.unwrap_or(0.0)));
    s.padding = by_direction(edge_values(spec, "p"), rtl).map(|v| LengthPercentage::length(v.unwrap_or(0.0)));
    if let Some(g) = spec.props.get("gap") {
        let g = LengthPercentage::length(g.parse().unwrap());
        s.gap = Size { width: g, height: g };
    }
    if spec.props.get("pos").map(String::as_str) == Some("abs") {
        s.position = Position::Absolute;
        s.inset = by_direction(edge_values(spec, "ins"), rtl).map(|v| v.map_or(LengthPercentageAuto::auto(), LengthPercentageAuto::length));
    }
    if spec.props.contains_key("wrap") {
        s.flex_wrap = FlexWrap::Wrap;
    }
    if let Some(g) = spec.props.get("grid") {
        s.display = Display::Grid;
        s.grid_template_columns = g
            .split(',')
            .map(|t| -> GridTemplateComponent<String> {
                if t == "max" {
                    max_content()
                } else if let Some(f) = t.strip_suffix("fr") {
                    fr(f.parse::<f32>().unwrap())
                } else {
                    length(t.parse::<f32>().unwrap())
                }
            })
            .collect();
    }
    if let Some(c) = spec.props.get("cell") {
        let (r, col) = c.split_once('.').unwrap();
        let (r, col): (i16, i16) = (r.parse().unwrap(), col.parse().unwrap());
        s.grid_row = Line::<GridPlacement<String>> { start: line(r + 1), end: line(r + 2) };
        s.grid_column = Line::<GridPlacement<String>> { start: line(col + 1), end: line(col + 2) };
    }
    s
}

fn prop_named(v: &str) -> Prop {
    match v {
        "w" => Prop::W,
        "h" => Prop::H,
        "minw" => Prop::MinW,
        "maxw" => Prop::MaxW,
        "minh" => Prop::MinH,
        "maxh" => Prop::MaxH,
        "x" => Prop::X,
        "y" => Prop::Y,
        "r" => Prop::R,
        "b" => Prop::B,
        "cx" => Prop::Cx,
        "cy" => Prop::Cy,
        "bl" => Prop::Bl,
        _ => fail(&format!("bad property name {v}")),
    }
}

fn var_named(v: &str) -> Var {
    match v {
        "l" => Var::L,
        "t" => Var::T,
        "r" => Var::R,
        "b" => Var::B,
        "w" => Var::W,
        "h" => Var::H,
        "cx" => Var::Cx,
        "cy" => Var::Cy,
        _ => fail(&format!("bad variable name {v}")),
    }
}

fn split_term(term: &str) -> (f32, Option<String>) {
    let (sign, term) = match term.strip_prefix('-') {
        Some(rest) => (-1.0, rest),
        None => (1.0, term),
    };
    if let Some((c, operand)) = term.split_once('*') {
        return (sign * c.parse::<f32>().unwrap(), Some(operand.to_string()));
    }
    if term.chars().any(|c| c.is_ascii_lowercase() || c == '$') {
        (sign, Some(term.to_string()))
    } else {
        (sign * term.parse::<f32>().unwrap(), None)
    }
}

fn parse_refs(target: usize, all: &str) -> Vec<Ref> {
    all.split(';')
        .map(|one| {
            let (p, expr) = one.split_once(':').unwrap_or_else(|| fail(&format!("bad reference {one}")));
            let mut r = Ref { target, prop: prop_named(p), terms: Vec::new(), offset: 0.0 };
            for term in expr.split('+') {
                let (coef, operand) = split_term(term);
                let Some(operand) = operand else {
                    r.offset += coef;
                    continue;
                };
                let (node, prop) = operand.split_once('.').unwrap_or_else(|| fail(&format!("bad operand {operand}")));
                r.terms.push(RefTerm { node: if node == "p" { None } else { Some(node.parse().unwrap()) }, prop: prop_named(prop), factor: coef });
            }
            r
        })
        .collect()
}

fn op_at(v: &str) -> (Op, usize) {
    if v.starts_with("<=") {
        (Op::Le, 2)
    } else if v.starts_with(">=") {
        (Op::Ge, 2)
    } else if v.starts_with('<') {
        (Op::Lt, 1)
    } else if v.starts_with('>') {
        (Op::Gt, 1)
    } else {
        (Op::Eq, 1)
    }
}

fn side_operand(v: &str) -> (Operand, f32, f32) {
    if v.starts_with("aw") || v.starts_with("ah") {
        let factor = v.get(3..).filter(|_| v.as_bytes().get(2) == Some(&b'*')).map_or(1.0, |f| f.parse().unwrap());
        return (if v.as_bytes()[1] == b'w' { Operand::Width } else { Operand::Height }, factor, 0.0);
    }
    (Operand::Constant, 1.0, v.parse().unwrap())
}

fn condition(v: &str) -> Cond {
    if let Some(rest) = v.strip_prefix("mark:") {
        return Cond::Mark { subject: rest.parse().unwrap(), negate: false };
    }
    if let Some(rest) = v.strip_prefix("!mark:") {
        return Cond::Mark { subject: rest.parse().unwrap(), negate: true };
    }
    let o = v.find(['<', '>', '=']).unwrap_or_else(|| fail(&format!("bad condition {v}")));
    let (op, width) = op_at(&v[o..]);
    let (right, factor, value) = side_operand(&v[o + width..]);
    if v.starts_with("sb") {
        return Cond::SafeBottom { op, value };
    }
    let (left, _, _) = side_operand(&v[..o]);
    Cond::Size { left, op, right, factor, value }
}

fn strength_named(v: &str) -> f64 {
    match v {
        "required" => -1.0,
        "strong" => 1_000_000.0,
        "medium" => 1_000.0,
        _ => 1.0,
    }
}

struct Model {
    items: Vec<Item>,
    refs: Vec<Ref>,
    rels: Vec<Rel>,
    free_counts: Vec<usize>,
    texts: Vec<Option<TextData>>,
}

fn model(sc: &Scenario, rtl: bool) -> Model {
    let n = sc.nodes.len();
    let mut items = Vec::with_capacity(n);
    let mut refs = Vec::new();
    let mut texts = Vec::with_capacity(n);
    for (i, spec) in sc.nodes.iter().enumerate() {
        let p = &spec.props;
        let kind = if spec.text {
            Kind::Text
        } else if p.contains_key("alt") {
            Kind::Alt
        } else if p.contains_key("solve") {
            Kind::Solve
        } else if spec.children.is_empty() && p.contains_key("ar") && !p.contains_key("w") && !p.contains_key("h") {
            Kind::Ratio
        } else {
            Kind::Box
        };
        let mut item = Item::new(kind, style(spec, rtl, sc.min_zero), if spec.parent >= 0 { Some(spec.parent as usize) } else { None });
        item.children = spec.children.clone();
        for (a, key) in ["w", "h"].iter().enumerate() {
            match p.get(*key).map(|v| parse_len(v)) {
                Some(Len::Points(v)) => item.fixed[a] = Some(v),
                Some(Len::Percent(v, o)) => item.percent[a] = Some((v, o)),
                _ => {}
            }
        }
        for key in ["w", "h", "minw", "maxw", "minh", "maxh"] {
            if let Some(Len::Percent(v, o)) = p.get(key).map(|s| parse_len(s)) {
                if o != 0.0 {
                    let parent = if key.ends_with('h') { Prop::H } else { Prop::W };
                    refs.push(Ref { target: i, prop: prop_named(key), terms: vec![RefTerm { node: None, prop: parent, factor: v }], offset: o });
                }
            }
        }
        let m = edge_values(spec, "m");
        let pd = edge_values(spec, "p");
        item.margin = m.map(|v| v.unwrap_or(0.0));
        item.padding = pd.map(|v| v.unwrap_or(0.0));
        item.trail = p.get("trail").map(|v| v.parse().unwrap());
        item.trail_gap = p.get("tgap").map_or(0.0, |v| v.parse().unwrap());
        item.trail_below_if_rtl = p.get("trule").map(String::as_str) == Some("rtl");
        item.fit = p.get("fit").map_or(0.0, |v| v.parse().unwrap());
        item.longest = p.get("tw").map(String::as_str) == Some("longest");
        item.when = p.get("when").map(|v| condition(v));
        item.mark = p.contains_key("mark");
        if let Some(a) = p.get("anchor") {
            item.anchor = Some(Anchor {
                node: a.parse().unwrap(),
                range: p.get("range").map(|r| {
                    let (f, t) = r.split_once('-').unwrap();
                    (f.parse().unwrap(), t.parse().unwrap())
                }),
                x: match p.get("ax").map(String::as_str) {
                    Some("end") => AnchorX::End,
                    Some("center") => AnchorX::Center,
                    _ => AnchorX::Start,
                },
                side: match p.get("ay").map(String::as_str) {
                    Some("below") => Side::Below,
                    Some("auto") => Side::Either,
                    _ => Side::Above,
                },
                clamp: p.contains_key("clamp"),
            });
        }
        if let Some(r) = p.get("ref") {
            refs.extend(parse_refs(i, r));
        }
        items.push(item);
        texts.push(if spec.text { Some(parse_text(spec)) } else { None });
    }
    let mut free_names: HashMap<usize, Vec<String>> = HashMap::new();
    let mut rels = Vec::new();
    for (container, line) in &sc.rels {
        let fields: Vec<&str> = line.split(' ').collect();
        if fields.len() != 4 {
            fail(&format!("bad relation {line}"));
        }
        let names = free_names.entry(*container).or_default();
        let mut rel = Rel {
            container: *container,
            terms: Vec::new(),
            constant: 0.0,
            op: match fields[1] {
                "<=" => -1,
                ">=" => 1,
                _ => 0,
            },
            strength: strength_named(fields[3]),
        };
        for (side, expr) in [(1.0, fields[0]), (-1.0, fields[2])] {
            for term in expr.split('+') {
                let (coef, operand) = split_term(term);
                let Some(operand) = operand else {
                    rel.constant += side * coef as f64;
                    continue;
                };
                if let Some(name) = operand.strip_prefix('$') {
                    let index = names.iter().position(|n| n == name).unwrap_or_else(|| {
                        names.push(name.to_string());
                        names.len() - 1
                    });
                    rel.terms.push(RelTerm { node: None, var: Var::Free, free: index, coef: side * coef as f64 });
                    continue;
                }
                let (node, var) = operand.split_once('.').unwrap();
                rel.terms.push(RelTerm { node: Some(node.parse().unwrap()), var: var_named(var), free: 0, coef: side * coef as f64 });
            }
        }
        rels.push(rel);
    }
    let mut free_counts = vec![0; n];
    for (c, names) in free_names {
        free_counts[c] = names.len();
    }
    Model { items, refs, rels, free_counts, texts }
}

struct Bench {
    sc: Scenario,
    rtl: bool,
    opts: Options,
    model: Model,
}

impl Bench {
    fn build(&self, rows: &[usize]) -> Engine<FixedMeasurer> {
        let measurer = FixedMeasurer { texts: self.model.texts.clone(), cost_us: self.opts.cost_us, memo: self.opts.memo, line_memo: self.opts.line_memo };
        Engine::new(
            self.model.items.clone(),
            rows,
            self.model.refs.clone(),
            self.model.rels.clone(),
            self.model.free_counts.clone(),
            self.sc.safe_bottom,
            self.sc.width,
            self.sc.height,
            self.rtl,
            measurer,
        )
    }

    fn build_all(&self) -> Engine<FixedMeasurer> {
        self.build(&self.sc.nodes[0].children)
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

fn reset() {
    CALLS.store(0, Ordering::Relaxed);
    MEASURED.store(0, Ordering::Relaxed);
    COMPUTED.store(0, Ordering::Relaxed);
    SOLVER_NS.store(0, Ordering::Relaxed);
    SOLVES.store(0, Ordering::Relaxed);
}

fn frames(engine: &Engine<FixedMeasurer>) -> Vec<Option<[i64; 4]>> {
    engine
        .frames
        .iter()
        .map(|f| if f.hidden { None } else { Some([f.x.round() as i64, f.y.round() as i64, f.w.round() as i64, f.h.round() as i64]) })
        .collect()
}

fn hash_frames(fs: &[Option<[i64; 4]>]) -> u64 {
    let mut h: u64 = 14695981039346656037;
    for f in fs {
        for &v in &f.unwrap_or([0; 4]) {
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
        "{{\"engine\":\"f2\",\"scenario\":\"{}\",\"dir\":\"{}\",\"measure\":\"{measure}\",\"cost_us\":{},\"memo\":{},\"line_memo\":{}",
        b.sc.name,
        if b.rtl { "rtl" } else { "ltr" },
        b.opts.cost_us,
        b.opts.memo,
        b.opts.line_memo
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
    let mut solvers = Vec::new();
    let (mut calls, mut measured, mut computed, mut solves, mut refused) = (0, 0, 0, 0, 0);
    let mut first = Vec::new();
    let mut spent = 0.0;
    while layouts.is_empty() || (spent < 2e6 && layouts.len() < 31) {
        let t0 = Instant::now();
        let mut engine = b.build_all();
        let t1 = Instant::now();
        reset();
        engine.layout();
        let t2 = Instant::now();
        if layouts.is_empty() {
            calls = CALLS.load(Ordering::Relaxed);
            measured = MEASURED.load(Ordering::Relaxed);
            computed = COMPUTED.load(Ordering::Relaxed);
            solves = SOLVES.load(Ordering::Relaxed);
            refused = engine.refused();
            first = frames(&engine);
        }
        builds.push(micros(t0, t1));
        layouts.push(micros(t1, t2));
        solvers.push(SOLVER_NS.load(Ordering::Relaxed) as f64 / 1000.0);
        spent += micros(t0, t2);
    }
    let n = layouts.len();
    let solver_us = rank(solvers, 0.5);
    let measure = match b.sc.mode {
        ScenarioMode::Rows => "open",
        ScenarioMode::Record => "record",
        ScenarioMode::Whole => "whole",
    };
    emit(format!(
        "{},\"n\":{n},\"nodes\":{},\"layout_p50_us\":{:.3},\"layout_p90_us\":{:.3},\"layout_min_us\":{:.3},\"build_p50_us\":{:.3},\"calls\":{calls},\"measured\":{measured},\"computed\":{computed},\"solver_us\":{solver_us:.3},\"solves\":{solves},\"refused\":{refused},\"hash\":\"{:016x}\"}}",
        head(measure, b),
        b.sc.nodes.len(),
        rank(layouts.clone(), 0.5),
        rank(layouts.clone(), 0.9),
        rank(layouts, 0.0),
        rank(builds, 0.5),
        hash_frames(&first)
    ));
    if let Some(dir) = frames_dir {
        let path = format!("{dir}/f2.{}.{}.frames", b.sc.name, if b.rtl { "rtl" } else { "ltr" });
        let text: String = first
            .iter()
            .map(|f| match f {
                Some(f) => format!("{} {} {} {}\n", f[0], f[1], f[2], f[3]),
                None => "hidden\n".to_string(),
            })
            .collect();
        fs::write(&path, text).unwrap_or_else(|_| fail(&format!("cannot write {path}")));
    }
}

fn warm(b: &Bench) {
    let mut engine = b.build_all();
    engine.layout();
    let mut times = Vec::new();
    let mut solver = Vec::new();
    for _ in 0..64 {
        for (i, spec) in b.sc.nodes.iter().enumerate() {
            if spec.text {
                engine.mark_dirty(i);
            }
        }
        SOLVER_NS.store(0, Ordering::Relaxed);
        let t0 = Instant::now();
        engine.layout();
        times.push(micros(t0, Instant::now()));
        solver.push(SOLVER_NS.load(Ordering::Relaxed) as f64 / 1000.0);
    }
    emit(format!("{},\"n\":{},\"p50_us\":{:.3},\"solver_p50_us\":{:.3}}}", head("warm", b), times.len(), rank(times, 0.5), rank(solver, 0.5)));
}

fn rows(b: &Bench) {
    let mut times = Vec::new();
    for &r in &b.sc.nodes[0].children {
        let mut best = 0.0;
        for k in 0..3 {
            let mut engine = b.build(&[r]);
            let t0 = Instant::now();
            engine.layout();
            let t = micros(t0, Instant::now());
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

fn toggle(engine: &mut Engine<FixedMeasurer>, i: usize) {
    let t = engine.measurer().texts[i].as_mut().unwrap();
    t.extra = !t.extra;
    t.forget();
    engine.mark_dirty(i);
}

fn change(b: &Bench) {
    let targets: Vec<usize> = (0..b.sc.nodes.len()).filter(|&i| b.sc.nodes[i].text && b.sc.nodes[i].props.contains_key("chg")).collect();
    let k = targets.len().min(100);
    if k == 0 {
        return;
    }
    let mut engine = b.build_all();
    engine.layout();
    let (mut times, mut calls, mut measured, mut computed) = (Vec::new(), Vec::new(), Vec::new(), Vec::new());
    for j in 0..k {
        let i = targets[j * targets.len() / k];
        toggle(&mut engine, i);
        reset();
        let t0 = Instant::now();
        engine.layout();
        times.push(micros(t0, Instant::now()));
        calls.push(CALLS.load(Ordering::Relaxed) as f64);
        measured.push(MEASURED.load(Ordering::Relaxed) as f64);
        computed.push(COMPUTED.load(Ordering::Relaxed) as f64);
        toggle(&mut engine, i);
        engine.layout();
    }
    emit(format!(
        "{},\"n\":{},\"p50_us\":{:.3},\"p90_us\":{:.3},\"max_us\":{:.3},\"calls_p50\":{:.0},\"calls_max\":{:.0},\"measured_p50\":{:.0},\"measured_max\":{:.0},\"computed_p50\":{:.0}}}",
        head("change", b),
        times.len(),
        rank(times.clone(), 0.5),
        rank(times.clone(), 0.9),
        rank(times, 1.0),
        rank(calls.clone(), 0.5),
        rank(calls, 1.0),
        rank(measured.clone(), 0.5),
        rank(measured, 1.0),
        rank(computed, 0.5)
    ));
}

fn constraint(terms: &[(Variable, f64)], constant: f64, op: RelationalOperator, strength: Strength) -> Constraint {
    Constraint::new(Expression::new(terms.iter().map(|(v, c)| Term::new(*v, *c)).collect(), constant), op, strength)
}

fn wall() {
    const LEVELS: usize = 9;
    const STATIONS: usize = 40;
    let gap = 0.03;
    let mut times = Vec::new();
    let mut spent = 0.0;
    let mut check = 0.0;
    let mut refused = 0;
    while times.is_empty() || (spent < 2e6 && times.len() < 31) {
        let t0 = Instant::now();
        let mut s = Solver::new();
        let lines: Vec<Vec<Variable>> = (0..LEVELS).map(|_| (0..STATIONS).map(|_| Variable::new()).collect()).collect();
        let drawn: Vec<Vec<f64>> = (0..LEVELS)
            .map(|l| (0..STATIONS).map(|k| 0.004 * l as f64 + 0.002 * (1.7 * l as f64 + 0.9 * k as f64).sin()).collect())
            .collect();
        let mut held = vec![vec![false; STATIONS]; LEVELS];
        refused = 0;
        let mut hold = |s: &mut Solver, held: &mut Vec<Vec<bool>>, l: usize, k: usize| {
            if !held[l][k] {
                held[l][k] = true;
                let _ = s.add_constraint(constraint(&[(lines[l][k], 1.0)], 0.0, RelationalOperator::Equal, Strength::WEAK));
            }
        };
        for l in 0..LEVELS {
            for k in 0..STATIONS {
                hold(&mut s, &mut held, l, k);
                refused += s.add_constraint(constraint(&[(lines[l][k], 1.0)], 0.0, RelationalOperator::GreaterOrEqual, Strength::REQUIRED)).is_err() as u32;
                if l == 0 {
                    refused += s
                        .add_constraint(constraint(&[(lines[0][k], 1.0)], drawn[0][k] - gap, RelationalOperator::GreaterOrEqual, Strength::STRONG))
                        .is_err() as u32;
                    continue;
                }
                let odd = l % 2 == 1;
                for side in 0..2 {
                    let j = if odd == (side == 0) { k as i64 } else { k as i64 - 1 };
                    if j < 0 || j as usize + 1 >= STATIONS {
                        continue;
                    }
                    let j = j as usize;
                    let (pair, single) = if side == 0 { (l - 1, l) } else { (l, l - 1) };
                    hold(&mut s, &mut held, pair, j);
                    hold(&mut s, &mut held, pair, j + 1);
                    let sign = if side == 0 { 1.0 } else { -1.0 };
                    let terms = [(lines[single][k], sign), (lines[pair][j], -0.5 * sign), (lines[pair][j + 1], -0.5 * sign)];
                    let constant = sign * (drawn[single][k] - 0.5 * (drawn[pair][j] + drawn[pair][j + 1])) - gap;
                    refused += s.add_constraint(constraint(&terms, constant, RelationalOperator::GreaterOrEqual, Strength::STRONG)).is_err() as u32;
                }
            }
        }
        check = lines.iter().flatten().map(|v| s.get_value(*v)).sum::<f64>();
        let t = micros(t0, Instant::now());
        times.push(t);
        spent += t;
    }
    emit(format!(
        "{{\"engine\":\"f2\",\"scenario\":\"wall\",\"dir\":\"ltr\",\"measure\":\"wall\",\"n\":{},\"p50_us\":{:.3},\"min_us\":{:.3},\"sum\":{check:.6},\"refused\":{refused}}}",
        times.len(),
        rank(times.clone(), 0.5),
        rank(times, 0.0)
    ));
}

fn main() {
    let mut positional = Vec::new();
    let mut opts = Options::default();
    let mut args = std::env::args().skip(1);
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--cost" => opts.cost_us = args.next().and_then(|v| v.parse().ok()).unwrap_or_else(|| fail("--cost needs microseconds")),
            "--memo" => opts.memo = true,
            "--line-memo" => opts.line_memo = true,
            "--wall" => {
                wall();
                return;
            }
            _ => positional.push(arg),
        }
    }
    if positional.len() < 3 || positional.len() > 4 {
        fail("usage: f2-bench <scenarios> <scenario> ltr|rtl [frames dir] [--cost <us>] [--memo | --line-memo] | --wall");
    }
    let rtl = positional[2] == "rtl";
    let sc = load(&positional[0], &positional[1]);
    let model = model(&sc, rtl);
    let b = Bench { sc, rtl, opts, model };
    open(&b, positional.get(3).map(String::as_str));
    if b.sc.mode == ScenarioMode::Rows {
        rows(&b);
        change(&b);
    }
    if b.sc.mode == ScenarioMode::Record && !b.sc.rels.is_empty() {
        warm(&b);
    }
    let _ = Direction::Ltr;
}
