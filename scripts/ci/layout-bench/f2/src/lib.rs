use std::sync::atomic::{AtomicU64, Ordering};
use std::time::Instant;

use kasuari::{Constraint, Expression, RelationalOperator, Solver, Strength, Term, Variable};
use taffy::{
    AlignItems, AvailableSpace, Cache, CacheTree, Dimension, Direction, Display, Layout, LayoutContainingBlock,
    LayoutFlexboxContainer, LayoutGridContainer, LayoutInput, LayoutOutput, LayoutPartialTree, LengthPercentageAuto,
    Line, NodeId, Point, Position, RequestedAxis, RoundTree, RunMode, Size, SizingMode, Style, TraversePartialTree,
    TraverseTree, compute_cached_layout, compute_flexbox_layout, compute_grid_layout, compute_hidden_layout,
    compute_leaf_layout, compute_oof_layout, compute_root_layout, round_layout,
    style_helpers::{fr, line, max_content},
};

pub static CALLS: AtomicU64 = AtomicU64::new(0);
pub static MEASURED: AtomicU64 = AtomicU64::new(0);
pub static COMPUTED: AtomicU64 = AtomicU64::new(0);
pub static SOLVER_NS: AtomicU64 = AtomicU64::new(0);
pub static SOLVES: AtomicU64 = AtomicU64::new(0);

const FAR: f64 = 10_000_000.0;
const NATURAL: f64 = 10_000.0;
const BASELINE: f32 = 15.0;

#[derive(Clone, Copy, Default, Debug)]
pub struct Metrics {
    pub width: f32,
    pub height: f32,
    pub first_baseline: f32,
    pub last_baseline: f32,
    pub last_line_end: f32,
    pub longest_line: f32,
    pub lines: u32,
    pub rtl: bool,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Mode {
    Undefined,
    Exactly,
    AtMost,
    MinContent,
}

pub trait Measurer {
    fn measure(&mut self, text: usize, mode: Mode, width: f32, scale: f32) -> Metrics;
    fn range(&self, text: usize, width: f32, scale: f32, from: usize, to: usize) -> [f32; 4];
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Kind {
    Box,
    Text,
    Ratio,
    Alt,
    Solve,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Prop {
    W,
    H,
    MinW,
    MaxW,
    MinH,
    MaxH,
    X,
    Y,
    R,
    B,
    Cx,
    Cy,
    Bl,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Var {
    L,
    T,
    R,
    B,
    W,
    H,
    Cx,
    Cy,
    Free,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Op {
    Lt,
    Le,
    Eq,
    Ge,
    Gt,
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Operand {
    Width,
    Height,
    Constant,
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Cond {
    Size { left: Operand, op: Op, right: Operand, factor: f32, value: f32 },
    SafeBottom { op: Op, value: f32 },
    Mark { subject: usize, negate: bool },
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum AnchorX {
    Start,
    Center,
    End,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Side {
    Above,
    Below,
    Either,
}

#[derive(Clone, Copy, Debug)]
pub struct Anchor {
    pub node: usize,
    pub range: Option<(usize, usize)>,
    pub x: AnchorX,
    pub side: Side,
    pub clamp: bool,
}

#[derive(Clone, Copy, Debug)]
pub struct RefTerm {
    pub node: Option<usize>,
    pub prop: Prop,
    pub factor: f32,
}

#[derive(Clone, Debug)]
pub struct Ref {
    pub target: usize,
    pub prop: Prop,
    pub terms: Vec<RefTerm>,
    pub offset: f32,
}

#[derive(Clone, Copy, Debug)]
pub struct RelTerm {
    pub node: Option<usize>,
    pub var: Var,
    pub free: usize,
    pub coef: f64,
}

#[derive(Clone, Debug)]
pub struct Rel {
    pub container: usize,
    pub terms: Vec<RelTerm>,
    pub constant: f64,
    pub op: i8,
    pub strength: f64,
}

#[derive(Clone, Debug)]
pub struct Item {
    pub kind: Kind,
    pub style: Style,
    pub parent: Option<usize>,
    pub children: Vec<usize>,
    pub fixed: [Option<f32>; 2],
    pub percent: [Option<(f32, f32)>; 2],
    pub margin: [f32; 4],
    pub padding: [f32; 4],
    pub trail: Option<usize>,
    pub trail_gap: f32,
    pub trail_below_if_rtl: bool,
    pub fit: f32,
    pub longest: bool,
    pub when: Option<Cond>,
    pub mark: bool,
    pub anchor: Option<Anchor>,
}

impl Item {
    pub fn new(kind: Kind, style: Style, parent: Option<usize>) -> Item {
        Item {
            kind,
            style,
            parent,
            children: Vec::new(),
            fixed: [None, None],
            percent: [None, None],
            margin: [0.0; 4],
            padding: [0.0; 4],
            trail: None,
            trail_gap: 0.0,
            trail_below_if_rtl: false,
            fit: 0.0,
            longest: false,
            when: None,
            mark: false,
            anchor: None,
        }
    }
}

#[derive(Clone, Copy, Default, Debug)]
pub struct Frame {
    pub x: f32,
    pub y: f32,
    pub w: f32,
    pub h: f32,
    pub hidden: bool,
}

struct SolveState {
    solver: Solver,
    children: Vec<usize>,
    vars: Vec<[Variable; 4]>,
    cw: Variable,
    ch: Variable,
    minw: Variable,
    maxw: Variable,
    minh: Variable,
    maxh: Variable,
    free: Vec<Variable>,
    refused: u64,
}

struct TNode {
    kind: Kind,
    style: Style,
    display: Display,
    children: Vec<usize>,
    cache: Cache,
    unrounded: Layout,
    final_layout: Layout,
    hoisted: Vec<NodeId>,
    metrics: Metrics,
    scale: f32,
    trail_after: bool,
    trail_y: f32,
    chosen: Option<usize>,
    hidden: bool,
    solve: Option<Box<SolveState>>,
    solved: [f32; 4],
}

struct Info {
    trail: Option<usize>,
    trail_gap: f32,
    trail_below_if_rtl: bool,
    fit: f32,
    longest: bool,
    padding: [f32; 4],
    fixed: [Option<f32>; 2],
}

pub struct Tree<M: Measurer> {
    nodes: Vec<TNode>,
    info: Vec<Info>,
    measurer: M,
    trailer_size: Vec<[f32; 2]>,
    rels: Vec<Rel>,
    free_counts: Vec<usize>,
    rtl: bool,
}

pub struct ChildIter<'a>(std::slice::Iter<'a, usize>);

impl Iterator for ChildIter<'_> {
    type Item = NodeId;
    fn next(&mut self) -> Option<Self::Item> {
        self.0.next().copied().map(NodeId::from)
    }
}

fn add(solver: &mut Solver, terms: &[(Variable, f64)], constant: f64, op: i8, strength: f64) -> bool {
    let expression = Expression::new(terms.iter().map(|(v, c)| Term::new(*v, *c)).collect(), constant);
    let operator = match op {
        -1 => RelationalOperator::LessOrEqual,
        1 => RelationalOperator::GreaterOrEqual,
        _ => RelationalOperator::Equal,
    };
    let strength = if strength < 0.0 { Strength::REQUIRED } else { Strength::new(strength) };
    solver.add_constraint(Constraint::new(expression, operator, strength)).is_ok()
}

fn input(
    known: Size<Option<f32>>,
    available: Size<AvailableSpace>,
    parent: Size<Option<f32>>,
    run_mode: RunMode,
) -> LayoutInput {
    LayoutInput {
        known_dimensions: known,
        known_dimensions_are_definite: Size { width: true, height: true },
        parent_size: parent,
        available_space: available,
        sizing_mode: SizingMode::InherentSize,
        axis: RequestedAxis::Both,
        run_mode,
        vertical_margins_are_collapsible: Line::FALSE,
    }
}

impl<M: Measurer> Tree<M> {
    fn layout_at(&mut self, child: usize, x: f32, y: f32, size: Size<f32>, order: u32) {
        let layout = Layout { location: Point { x, y }, size, ..Layout::with_order(order) };
        self.set_unrounded_layout(NodeId::from(child), &layout);
    }

    fn compute_text(&mut self, i: usize, inputs: LayoutInput) -> LayoutOutput {
        let Tree { nodes, info, measurer, trailer_size, rtl, .. } = self;
        let rtl = *rtl;
        let info = &info[i];
        let trailer = info.trail.map(|r| trailer_size[r]);
        let node = &mut nodes[i];
        let mut last: Option<(Metrics, f32, bool, f32)> = None;
        let output = compute_leaf_layout(inputs, &node.style, |_, _| 0.0, |known, available| {
            let (mode, width) = match (known.width, available.width) {
                (Some(w), _) => (Mode::Exactly, w),
                (None, AvailableSpace::Definite(w)) => (Mode::AtMost, w),
                (None, AvailableSpace::MinContent) => (Mode::MinContent, 0.0),
                (None, AvailableSpace::MaxContent) => (Mode::Undefined, 0.0),
            };
            let bounded = matches!(mode, Mode::Exactly | Mode::AtMost);
            let mut scale = 1.0;
            if info.fit > 0.0 && bounded {
                let whole = measurer.measure(i, Mode::Undefined, 0.0, 1.0);
                if whole.width > width + 0.01 {
                    let steps = ((1.0 - width / whole.width) / 0.05 - 0.0001).ceil() as i32;
                    scale = info.fit.max((20 - steps) as f32 / 20.0);
                }
            }
            let m = measurer.measure(i, mode, width, scale);
            let mut w = if info.longest { m.longest_line.min(m.width) } else { m.width };
            let mut h = m.height;
            let mut after = false;
            let mut trail_y = 0.0;
            if let Some([rw, rh]) = trailer {
                let allowed = if info.trail_below_if_rtl { !m.rtl } else { m.rtl == rtl };
                let avail = if bounded { width } else { f32::INFINITY };
                after = allowed && m.last_line_end + info.trail_gap + rw <= avail + 0.01;
                if after {
                    w = w.max(m.last_line_end + info.trail_gap + rw);
                    trail_y = m.last_baseline - BASELINE;
                } else {
                    w = w.max(rw);
                    h = m.height + rh;
                    trail_y = m.height;
                }
            }
            last = Some((m, scale, after, trail_y));
            Size { width: w, height: known.height.unwrap_or(h) }
        });
        if let Some((m, scale, after, trail_y)) = last {
            node.metrics = m;
            node.scale = scale;
            node.trail_after = after;
            node.trail_y = trail_y;
        }
        output
    }

    fn compute_ratio(&mut self, i: usize, inputs: LayoutInput) -> LayoutOutput {
        let style = &self.nodes[i].style;
        let r = style.aspect_ratio.unwrap_or(1.0);
        compute_leaf_layout(inputs, style, |_, _| 0.0, |known, available| match (known.width, known.height) {
            (Some(w), Some(h)) => Size { width: w, height: h },
            (Some(w), None) => Size { width: w, height: w / r },
            (None, Some(h)) => Size { width: h * r, height: h },
            (None, None) => {
                let most = |a: AvailableSpace| if let AvailableSpace::Definite(v) = a { v } else { f32::INFINITY };
                let w = most(available.width).min(most(available.height) * r);
                if w.is_finite() { Size { width: w, height: w / r } } else { Size::ZERO }
            }
        })
    }

    fn padding(&self, i: usize) -> [f32; 4] {
        self.info[i].padding
    }

    fn compute_alt(&mut self, i: usize, inputs: LayoutInput) -> LayoutOutput {
        let pad = self.padding(i);
        let (px, py) = (pad[0] + pad[2], pad[1] + pad[3]);
        let avail_w = inputs.known_dimensions.width.map(|w| w - px).or(match inputs.available_space.width {
            AvailableSpace::Definite(w) => Some(w - px),
            _ => None,
        });
        let shown: Vec<usize> = self.nodes[i].children.iter().copied().filter(|c| !self.nodes[*c].hidden).collect();
        let mut chosen = None;
        for (k, &c) in shown.iter().enumerate() {
            let space = Size { width: AvailableSpace::MaxContent, height: AvailableSpace::MaxContent };
            let ideal = self.compute_child_layout(NodeId::from(c), input(Size::NONE, space, Size { width: avail_w, height: None }, RunMode::ComputeSize)).size;
            let fits = avail_w.is_none_or(|w| ideal.width <= w + 0.01);
            if fits || k + 1 == shown.len() {
                chosen = Some((c, fits, k));
                break;
            }
        }
        let Some((c, fits, order)) = chosen else {
            let size = Size { width: inputs.known_dimensions.width.unwrap_or(px), height: inputs.known_dimensions.height.unwrap_or(py) };
            return LayoutOutput::from_outer_size(size);
        };
        let width = if fits { AvailableSpace::MaxContent } else { AvailableSpace::Definite(avail_w.unwrap_or(0.0)) };
        let space = Size { width, height: AvailableSpace::MaxContent };
        let out = self.compute_child_layout(NodeId::from(c), input(Size::NONE, space, Size { width: avail_w, height: None }, inputs.run_mode));
        let size = Size {
            width: inputs.known_dimensions.width.unwrap_or(out.size.width + px),
            height: inputs.known_dimensions.height.unwrap_or(out.size.height + py),
        };
        if inputs.run_mode == RunMode::PerformLayout {
            for &other in &shown {
                if other != c {
                    compute_hidden_layout(self, NodeId::from(other));
                }
            }
            let x = if self.rtl { size.width - pad[2] - out.size.width } else { pad[0] };
            self.layout_at(c, x, pad[1], out.size, order as u32);
            self.nodes[i].chosen = Some(c);
        }
        LayoutOutput::from_outer_size(size)
    }

    fn build_solve(&mut self, i: usize) {
        let children: Vec<usize> = self.nodes[i].children.clone();
        let mut solver = Solver::new();
        let vars: Vec<[Variable; 4]> = children.iter().map(|_| [Variable::new(), Variable::new(), Variable::new(), Variable::new()]).collect();
        let (cw, ch, minw, maxw, minh, maxh) = (Variable::new(), Variable::new(), Variable::new(), Variable::new(), Variable::new(), Variable::new());
        let free: Vec<Variable> = (0..self.free_counts[i]).map(|_| Variable::new()).collect();
        for (j, &c) in children.iter().enumerate() {
            let [l, t, w, h] = vars[j];
            add(&mut solver, &[(l, 1.0)], 0.0, 1, -1.0);
            add(&mut solver, &[(t, 1.0)], 0.0, 1, -1.0);
            add(&mut solver, &[(l, 1.0), (w, 1.0), (cw, -1.0)], 0.0, -1, -1.0);
            add(&mut solver, &[(t, 1.0), (h, 1.0), (ch, -1.0)], 0.0, -1, -1.0);
            add(&mut solver, &[(l, 1.0)], 0.0, 0, 1.0);
            add(&mut solver, &[(t, 1.0)], 0.0, 0, 1.0);
            let fixed = self.info[c].fixed;
            let _ = solver.add_edit_variable(w, Strength::new(if fixed[0].is_some() { 1_000_000.0 } else { NATURAL }));
            let _ = solver.add_edit_variable(h, Strength::new(if fixed[1].is_some() { 1_000_000.0 } else { NATURAL }));
        }
        add(&mut solver, &[(cw, 1.0), (maxw, -1.0)], 0.0, -1, -1.0);
        add(&mut solver, &[(ch, 1.0), (maxh, -1.0)], 0.0, -1, -1.0);
        add(&mut solver, &[(cw, 1.0), (minw, -1.0)], 0.0, 1, -1.0);
        add(&mut solver, &[(ch, 1.0), (minh, -1.0)], 0.0, 1, -1.0);
        add(&mut solver, &[(cw, 1.0)], 0.0, 0, 1.0);
        add(&mut solver, &[(ch, 1.0)], 0.0, 0, 1.0);
        for &f in &free {
            add(&mut solver, &[(f, 1.0)], 0.0, 0, 1.0);
        }
        for v in [minw, maxw, minh, maxh] {
            let _ = solver.add_edit_variable(v, Strength::STRONG);
        }
        let mut refused = 0;
        for rel in self.rels.iter().filter(|r| r.container == i) {
            let mut terms: Vec<(Variable, f64)> = Vec::new();
            let mut valid = true;
            for t in &rel.terms {
                if t.var == Var::Free {
                    match free.get(t.free) {
                        Some(&v) => terms.push((v, t.coef)),
                        None => valid = false,
                    }
                    continue;
                }
                let Some(node) = t.node else {
                    valid = false;
                    continue;
                };
                if node == i {
                    match t.var {
                        Var::W | Var::R => terms.push((cw, t.coef)),
                        Var::Cx => terms.push((cw, 0.5 * t.coef)),
                        Var::H | Var::B => terms.push((ch, t.coef)),
                        Var::Cy => terms.push((ch, 0.5 * t.coef)),
                        _ => {}
                    }
                    continue;
                }
                let Some(j) = children.iter().position(|&c| c == node) else {
                    valid = false;
                    continue;
                };
                let [l, top, w, h] = vars[j];
                match t.var {
                    Var::L => terms.push((l, t.coef)),
                    Var::T => terms.push((top, t.coef)),
                    Var::W => terms.push((w, t.coef)),
                    Var::H => terms.push((h, t.coef)),
                    Var::R => terms.extend([(l, t.coef), (w, t.coef)]),
                    Var::Cx => terms.extend([(l, t.coef), (w, 0.5 * t.coef)]),
                    Var::B => terms.extend([(top, t.coef), (h, t.coef)]),
                    _ => terms.extend([(top, t.coef), (h, 0.5 * t.coef)]),
                }
            }
            if !valid || !add(&mut solver, &terms, rel.constant, rel.op, rel.strength) {
                refused += 1;
            }
        }
        self.nodes[i].solve = Some(Box::new(SolveState { solver, children, vars, cw, ch, minw, maxw, minh, maxh, free, refused }));
    }

    fn compute_solve(&mut self, i: usize, inputs: LayoutInput) -> LayoutOutput {
        let started = Instant::now();
        if self.nodes[i].solve.is_none() {
            self.build_solve(i);
        }
        let mut spent = started.elapsed().as_nanos() as u64;
        let pad = self.padding(i);
        let (px, py) = (pad[0] + pad[2], pad[1] + pad[3]);
        let (children, vars) = {
            let s = self.nodes[i].solve.as_ref().unwrap();
            (s.children.clone(), s.vars.clone())
        };
        let open = Size { width: AvailableSpace::MaxContent, height: AvailableSpace::MaxContent };
        let mut natural = Vec::with_capacity(children.len());
        for &c in &children {
            let size = self.compute_child_layout(NodeId::from(c), input(Size::NONE, open, Size::NONE, RunMode::ComputeSize)).size;
            natural.push(size);
        }
        let bound = |known: Option<f32>, available: AvailableSpace, pad: f32| -> (f64, f64) {
            match (known, available) {
                (Some(v), _) => ((v - pad) as f64, (v - pad) as f64),
                (None, AvailableSpace::Definite(v)) => (0.0, (v - pad) as f64),
                _ => (0.0, FAR),
            }
        };
        let fixed = self.info[i].fixed;
        let known = Size { width: inputs.known_dimensions.width.or(fixed[0]), height: inputs.known_dimensions.height.or(fixed[1]) };
        let (minw, maxw) = bound(known.width, inputs.available_space.width, px);
        let (minh, maxh) = bound(known.height, inputs.available_space.height, py);
        let started = Instant::now();
        let mut values = Vec::with_capacity(children.len());
        {
            let s = self.nodes[i].solve.as_mut().unwrap();
            for (j, size) in natural.iter().enumerate() {
                let _ = s.solver.suggest_value(vars[j][2], size.width as f64);
                let _ = s.solver.suggest_value(vars[j][3], size.height as f64);
            }
            let _ = s.solver.suggest_value(s.minw, minw);
            let _ = s.solver.suggest_value(s.maxw, maxw);
            let _ = s.solver.suggest_value(s.minh, minh);
            let _ = s.solver.suggest_value(s.maxh, maxh);
            for v in &vars {
                values.push(s.solver.get_value(v[2]) as f32);
            }
        }
        spent += started.elapsed().as_nanos() as u64;
        let mut changed = false;
        for (j, &c) in children.iter().enumerate() {
            let w = values[j];
            if (w - natural[j].width).abs() < 0.01 {
                continue;
            }
            let space = Size { width: AvailableSpace::Definite(w), height: AvailableSpace::MaxContent };
            let size = self.compute_child_layout(NodeId::from(c), input(Size { width: Some(w), height: None }, space, Size::NONE, RunMode::ComputeSize)).size;
            let started = Instant::now();
            let s = self.nodes[i].solve.as_mut().unwrap();
            let _ = s.solver.suggest_value(vars[j][2], w as f64);
            let _ = s.solver.suggest_value(vars[j][3], size.height as f64);
            spent += started.elapsed().as_nanos() as u64;
            changed = true;
        }
        SOLVER_NS.fetch_add(spent, Ordering::Relaxed);
        SOLVES.fetch_add(if changed { 2 } else { 1 }, Ordering::Relaxed);
        let (frames, cw, ch) = {
            let s = self.nodes[i].solve.as_ref().unwrap();
            let frames: Vec<[f32; 4]> = vars.iter().map(|v| [0usize, 1, 2, 3].map(|q| s.solver.get_value(v[q]) as f32)).collect();
            (frames, s.solver.get_value(s.cw) as f32, s.solver.get_value(s.ch) as f32)
        };
        let size = Size {
            width: known.width.unwrap_or(cw + px),
            height: known.height.unwrap_or(ch + py),
        };
        if inputs.run_mode == RunMode::PerformLayout {
            for (j, &c) in children.iter().enumerate() {
                let [l, t, w, h] = frames[j];
                let known = Size { width: Some(w), height: Some(h) };
                let space = Size { width: AvailableSpace::Definite(w), height: AvailableSpace::Definite(h) };
                self.compute_child_layout(NodeId::from(c), input(known, space, Size::NONE, RunMode::PerformLayout));
                let x = if self.rtl { size.width - pad[2] - l - w } else { pad[0] + l };
                self.layout_at(c, x, pad[1] + t, Size { width: w, height: h }, j as u32);
                self.nodes[c].solved = [l, t, w, h];
            }
        }
        LayoutOutput::from_outer_size(size)
    }

    fn compute_uncached(&mut self, node: NodeId, inputs: LayoutInput) -> LayoutOutput {
        COMPUTED.fetch_add(1, Ordering::Relaxed);
        let i = usize::from(node);
        let mut output = match self.nodes[i].kind {
            Kind::Box => {
                if self.nodes[i].style.display == Display::Grid {
                    compute_grid_layout(self, node, inputs)
                } else {
                    compute_flexbox_layout(self, node, inputs)
                }
            }
            Kind::Text => self.compute_text(i, inputs),
            Kind::Ratio => self.compute_ratio(i, inputs),
            Kind::Alt => self.compute_alt(i, inputs),
            Kind::Solve => self.compute_solve(i, inputs),
        };
        if inputs.run_mode == RunMode::PerformLayout {
            compute_oof_layout(self, node, &mut output);
        }
        output
    }
}

impl<M: Measurer> TraversePartialTree for Tree<M> {
    type ChildIter<'a>
        = ChildIter<'a>
    where
        Self: 'a;

    fn child_ids(&self, node_id: NodeId) -> Self::ChildIter<'_> {
        ChildIter(self.nodes[usize::from(node_id)].children.iter())
    }

    fn child_count(&self, node_id: NodeId) -> usize {
        self.nodes[usize::from(node_id)].children.len()
    }

    fn get_child_id(&self, node_id: NodeId, index: usize) -> NodeId {
        NodeId::from(self.nodes[usize::from(node_id)].children[index])
    }
}

impl<M: Measurer> TraverseTree for Tree<M> {}

impl<M: Measurer> LayoutPartialTree for Tree<M> {
    type CustomIdent = String;

    type CoreContainerStyle<'a>
        = &'a Style
    where
        Self: 'a;

    fn get_core_container_style(&self, node_id: NodeId) -> Self::CoreContainerStyle<'_> {
        &self.nodes[usize::from(node_id)].style
    }

    fn set_unrounded_layout(&mut self, node_id: NodeId, layout: &Layout) {
        self.nodes[usize::from(node_id)].unrounded = *layout;
    }

    fn compute_child_layout(&mut self, node_id: NodeId, inputs: LayoutInput) -> LayoutOutput {
        if inputs.run_mode == RunMode::PerformHiddenLayout {
            return compute_hidden_layout(self, node_id);
        }
        compute_cached_layout(self, node_id, inputs, |tree, node, inputs| tree.compute_uncached(node, inputs))
    }
}

impl<M: Measurer> LayoutContainingBlock for Tree<M> {
    type OofItemStyle<'a>
        = &'a Style
    where
        Self: 'a;

    fn get_oof_item_style(&self, node_id: NodeId) -> Self::OofItemStyle<'_> {
        &self.nodes[usize::from(node_id)].style
    }

    fn clear_hoisted_children(&mut self, node_id: NodeId) {
        self.nodes[usize::from(node_id)].hoisted.clear();
    }

    fn add_hoisted_children(&mut self, node_id: NodeId, hoisted: &[NodeId]) {
        self.nodes[usize::from(node_id)].hoisted.extend_from_slice(hoisted);
    }
}

impl<M: Measurer> CacheTree for Tree<M> {
    fn cache_get(&self, node_id: NodeId, inputs: &LayoutInput) -> Option<LayoutOutput> {
        self.nodes[usize::from(node_id)].cache.get(inputs)
    }

    fn cache_store(&mut self, node_id: NodeId, inputs: &LayoutInput, layout_output: LayoutOutput) {
        self.nodes[usize::from(node_id)].cache.store(inputs, layout_output)
    }

    fn cache_clear(&mut self, node_id: NodeId) {
        self.nodes[usize::from(node_id)].cache.clear();
    }
}

impl<M: Measurer> LayoutFlexboxContainer for Tree<M> {
    type FlexboxContainerStyle<'a>
        = &'a Style
    where
        Self: 'a;

    type FlexboxItemStyle<'a>
        = &'a Style
    where
        Self: 'a;

    fn get_flexbox_container_style(&self, node_id: NodeId) -> Self::FlexboxContainerStyle<'_> {
        &self.nodes[usize::from(node_id)].style
    }

    fn get_flexbox_child_style(&self, child_node_id: NodeId) -> Self::FlexboxItemStyle<'_> {
        &self.nodes[usize::from(child_node_id)].style
    }
}

impl<M: Measurer> LayoutGridContainer for Tree<M> {
    type GridContainerStyle<'a>
        = &'a Style
    where
        Self: 'a;

    type GridItemStyle<'a>
        = &'a Style
    where
        Self: 'a;

    fn get_grid_container_style(&self, node_id: NodeId) -> Self::GridContainerStyle<'_> {
        &self.nodes[usize::from(node_id)].style
    }

    fn get_grid_child_style(&self, child_node_id: NodeId) -> Self::GridItemStyle<'_> {
        &self.nodes[usize::from(child_node_id)].style
    }
}

impl<M: Measurer> RoundTree for Tree<M> {
    fn get_unrounded_layout(&self, node_id: NodeId) -> Layout {
        self.nodes[usize::from(node_id)].unrounded
    }

    fn set_final_layout(&mut self, node_id: NodeId, layout: &Layout) {
        self.nodes[usize::from(node_id)].final_layout = *layout;
    }

    fn is_out_of_flow(&self, node_id: NodeId) -> bool {
        self.nodes[usize::from(node_id)].style.position == Position::Absolute
    }

    fn hoisted_child_count(&self, node_id: NodeId) -> usize {
        self.nodes[usize::from(node_id)].hoisted.len()
    }

    fn get_hoisted_child_id(&self, node_id: NodeId, index: usize) -> NodeId {
        self.nodes[usize::from(node_id)].hoisted[index]
    }
}

pub struct Engine<M: Measurer> {
    items: Vec<Item>,
    tree: Tree<M>,
    refs: Vec<Ref>,
    safe_bottom: f32,
    width: Option<f32>,
    height: Option<f32>,
    rtl: bool,
    anchored: Vec<usize>,
    pub frames: Vec<Frame>,
}

fn compare(left: f32, op: Op, right: f32) -> bool {
    match op {
        Op::Lt => left < right,
        Op::Le => left <= right,
        Op::Eq => left == right,
        Op::Ge => left >= right,
        Op::Gt => left > right,
    }
}

impl<M: Measurer> Engine<M> {
    pub fn new(
        mut items: Vec<Item>,
        roots: &[usize],
        refs: Vec<Ref>,
        rels: Vec<Rel>,
        free_counts: Vec<usize>,
        safe_bottom: f32,
        width: Option<f32>,
        height: Option<f32>,
        rtl: bool,
        measurer: M,
    ) -> Self {
        let n = items.len();
        let mut included = vec![false; n];
        let mut stack: Vec<usize> = roots.to_vec();
        included[0] = true;
        while let Some(i) = stack.pop() {
            included[i] = true;
            stack.extend(items[i].children.iter().copied());
        }
        items[0].children = items[0].children.iter().copied().filter(|c| roots.contains(c)).collect();
        let mut anchored = Vec::new();
        for i in 0..n {
            if included[i] && items[i].anchor.is_some() {
                anchored.push(i);
            }
        }
        for item in items.iter_mut() {
            item.style.direction = if rtl { Direction::Rtl } else { Direction::Ltr };
        }
        let nodes = items
            .iter()
            .enumerate()
            .map(|(i, item)| TNode {
                kind: item.kind,
                style: item.style.clone(),
                display: item.style.display,
                children: if included[i] { item.children.iter().copied().filter(|c| items[*c].anchor.is_none()).collect() } else { Vec::new() },
                cache: Cache::new(),
                unrounded: Layout::with_order(0),
                final_layout: Layout::with_order(0),
                hoisted: Vec::new(),
                metrics: Metrics::default(),
                scale: 1.0,
                trail_after: false,
                trail_y: 0.0,
                chosen: None,
                hidden: false,
                solve: None,
                solved: [0.0; 4],
            })
            .collect();
        let info = items
            .iter()
            .map(|item| Info {
                trail: item.trail,
                trail_gap: item.trail_gap,
                trail_below_if_rtl: item.trail_below_if_rtl,
                fit: item.fit,
                longest: item.longest,
                padding: item.padding,
                fixed: item.fixed,
            })
            .collect();
        let tree = Tree { nodes, info, measurer, trailer_size: vec![[0.0, 0.0]; n], rels, free_counts, rtl };
        Engine { items, tree, refs, safe_bottom, width, height, rtl, anchored, frames: vec![Frame::default(); n] }
    }

    pub fn measurer(&mut self) -> &mut M {
        &mut self.tree.measurer
    }

    pub fn mark_dirty(&mut self, node: usize) {
        let mut i = Some(node);
        while let Some(k) = i {
            self.tree.nodes[k].cache.clear();
            i = self.items[k].parent;
        }
    }

    pub fn scale_of(&self, node: usize) -> f32 {
        self.tree.nodes[node].scale
    }

    pub fn refused(&self) -> u64 {
        self.tree.nodes.iter().filter_map(|n| n.solve.as_ref()).map(|s| s.refused).sum()
    }

    fn estimate(&self, i: usize) -> [f32; 2] {
        let item = &self.items[i];
        let mut outer = match item.parent {
            None => [self.width.unwrap_or(f32::INFINITY), self.height.unwrap_or(f32::INFINITY)],
            Some(p) => {
                let e = self.estimate(p);
                [e[0] - item.margin[0] - item.margin[2], e[1] - item.margin[1] - item.margin[3]]
            }
        };
        for a in 0..2 {
            if let Some(v) = item.fixed[a] {
                outer[a] = v;
            } else if let (Some((value, offset)), Some(p)) = (item.percent[a], item.parent) {
                outer[a] = value * self.estimate(p)[a] + offset;
            }
        }
        [outer[0] - item.padding[0] - item.padding[2], outer[1] - item.padding[1] - item.padding[3]]
    }

    fn marked(&self, mut i: usize) -> bool {
        loop {
            if self.items[i].mark {
                return true;
            }
            match self.items[i].children.first() {
                Some(&c) => i = c,
                None => return false,
            }
        }
    }

    fn decide(&mut self) {
        for i in 0..self.items.len() {
            let Some(cond) = self.items[i].when else { continue };
            let holds = match cond {
                Cond::Mark { subject, negate } => self.marked(subject) != negate,
                Cond::SafeBottom { op, value } => compare(self.safe_bottom, op, value),
                Cond::Size { left, op, right, factor, value } => {
                    let avail = self.estimate(self.items[i].parent.unwrap_or(0));
                    let pick = |o: Operand| if o == Operand::Height { avail[1] } else { avail[0] };
                    let r = if right == Operand::Constant { value } else { pick(right) * factor };
                    compare(pick(left), op, r)
                }
            };
            let display = if holds { self.tree.nodes[i].display } else { Display::None };
            self.tree.nodes[i].hidden = !holds;
            if self.tree.nodes[i].style.display != display {
                self.tree.nodes[i].style.display = display;
                self.mark_dirty(i);
            }
        }
    }

    fn standalone(&mut self, i: usize) -> [f32; 2] {
        let est = self.estimate(self.items[i].parent.unwrap_or(0))[0];
        let open = Size { width: AvailableSpace::MaxContent, height: AvailableSpace::MaxContent };
        let size = self.tree.compute_child_layout(NodeId::from(i), input(Size::NONE, open, Size::NONE, RunMode::ComputeSize)).size;
        if size.width <= est + 0.01 {
            return [size.width, size.height];
        }
        let space = Size { width: AvailableSpace::Definite(est), height: AvailableSpace::MaxContent };
        let size = self.tree.compute_child_layout(NodeId::from(i), input(Size::NONE, space, Size { width: Some(est), height: None }, RunMode::ComputeSize)).size;
        [size.width, size.height]
    }

    fn apply_refs(&mut self) {
        let refs = self.refs.clone();
        for r in refs.iter().filter(|r| (r.prop as u8) <= (Prop::MaxH as u8)) {
            let mut value = r.offset;
            for t in &r.terms {
                value += t.factor
                    * match t.node {
                        None => {
                            let e = self.estimate(self.items[r.target].parent.unwrap_or(0));
                            if t.prop == Prop::H { e[1] } else { e[0] }
                        }
                        Some(s) => {
                            let size = self.standalone(s);
                            if t.prop == Prop::H { size[1] } else { size[0] }
                        }
                    };
            }
            let style = &mut self.tree.nodes[r.target].style;
            let length = LengthPercentageAuto::length(value);
            match r.prop {
                Prop::W => style.size.width = Dimension::length(value),
                Prop::H => style.size.height = Dimension::length(value),
                Prop::MinW => style.min_size.width = length,
                Prop::MaxW => style.max_size.width = length,
                Prop::MinH => style.min_size.height = length,
                _ => style.max_size.height = length,
            }
            self.mark_dirty(r.target);
        }
    }

    fn size_trailers(&mut self) {
        for i in 0..self.items.len() {
            if let Some(r) = self.items[i].trail {
                self.tree.trailer_size[r] = self.standalone(r);
                self.mark_dirty(i);
            }
        }
    }

    pub fn layout(&mut self) {
        self.decide();
        self.apply_refs();
        self.size_trailers();
        let available = Size {
            width: self.width.map_or(AvailableSpace::MaxContent, AvailableSpace::Definite),
            height: self.height.map_or(AvailableSpace::MaxContent, AvailableSpace::Definite),
        };
        compute_root_layout(&mut self.tree, NodeId::from(0usize), available);
        round_layout(&mut self.tree, NodeId::from(0usize));
        for f in self.frames.iter_mut() {
            *f = Frame::default();
        }
        self.compose(0, 0.0, 0.0, false);
        self.place_trailers();
        self.place_by_refs();
        self.place_anchored();
    }

    fn compose(&mut self, i: usize, x: f32, y: f32, hidden: bool) {
        let node = &self.tree.nodes[i];
        let gone = hidden || node.hidden;
        self.frames[i] = Frame { x, y, w: node.final_layout.size.width, h: node.final_layout.size.height, hidden: gone };
        let children = node.children.clone();
        let chosen = node.chosen;
        let alt = node.kind == Kind::Alt;
        for c in children {
            let l = self.tree.nodes[c].final_layout.location;
            self.compose(c, x + l.x, y + l.y, gone || (alt && chosen != Some(c)));
        }
    }

    fn shift(&mut self, i: usize, dx: f32, dy: f32) {
        self.frames[i].x += dx;
        self.frames[i].y += dy;
        for c in self.items[i].children.clone() {
            self.shift(c, dx, dy);
        }
    }

    fn place_trailers(&mut self) {
        for i in 0..self.items.len() {
            let Some(r) = self.items[i].trail else { continue };
            if self.frames[i].hidden {
                continue;
            }
            let t = self.frames[i];
            let tw = self.frames[r].w;
            let node = &self.tree.nodes[i];
            let gap = self.items[i].trail_gap;
            let start = if node.trail_after {
                if node.metrics.rtl == self.rtl { node.metrics.last_line_end + gap } else { t.w - node.metrics.last_line_end - gap - tw }
            } else {
                t.w - tw
            };
            let x = if self.rtl { t.x + t.w - start - tw } else { t.x + start };
            let y = t.y + node.trail_y;
            let (dx, dy) = (x - self.frames[r].x, y - self.frames[r].y);
            self.shift(r, dx, dy);
        }
    }

    fn place_term(&self, t: &RefTerm, container: usize) -> f32 {
        let c = self.frames[container];
        let Some(n) = t.node else {
            return if t.prop == Prop::H { c.h } else { c.w };
        };
        let s = self.frames[n];
        let x = if self.rtl { c.x + c.w - s.x - s.w } else { s.x - c.x };
        let y = s.y - c.y;
        match t.prop {
            Prop::H | Prop::MinH | Prop::MaxH => s.h,
            Prop::X => x,
            Prop::Y => y,
            Prop::R => x + s.w,
            Prop::B => y + s.h,
            Prop::Cx => x + s.w / 2.0,
            Prop::Cy => y + s.h / 2.0,
            Prop::Bl => y + self.tree.nodes[n].metrics.last_baseline,
            _ => s.w,
        }
    }

    fn place_by_refs(&mut self) {
        let refs = self.refs.clone();
        for r in refs.iter().filter(|r| (r.prop as u8) >= (Prop::X as u8)) {
            let container = self.items[r.target].parent.unwrap_or(0);
            let c = self.frames[container];
            let f = self.frames[r.target];
            let value = r.offset + r.terms.iter().map(|t| t.factor * self.place_term(t, container)).sum::<f32>();
            let mut start = if self.rtl { c.x + c.w - f.x - f.w } else { f.x - c.x };
            let mut y = f.y - c.y;
            match r.prop {
                Prop::X => start = value,
                Prop::R => start = value - f.w,
                Prop::Cx => start = value - f.w / 2.0,
                Prop::Y => y = value,
                Prop::B => y = value - f.h,
                Prop::Cy => y = value - f.h / 2.0,
                _ => y = value - self.tree.nodes[r.target].metrics.last_baseline,
            }
            let x = if self.rtl { c.x + c.w - start - f.w } else { c.x + start };
            self.shift(r.target, x - f.x, c.y + y - f.y);
        }
    }

    fn place_anchored(&mut self) {
        let (width, height) = (self.frames[0].w, self.frames[0].h);
        for k in self.anchored.clone() {
            let anchor = self.items[k].anchor.unwrap();
            let mut at = self.frames[anchor.node];
            if let Some((from, to)) = anchor.range {
                let scale = self.tree.nodes[anchor.node].scale;
                let r = self.tree.measurer.range(anchor.node, at.w, scale, from, to);
                let left = !self.tree.nodes[anchor.node].metrics.rtl;
                at.x = if left { at.x + r[0] } else { at.x + at.w - r[0] - r[2] };
                at.y += r[1];
                at.w = r[2];
                at.h = r[3];
            }
            let space = match anchor.side {
                Side::Above => at.y,
                Side::Below => height - at.y - at.h,
                Side::Either => height,
            };
            self.tree.nodes[k].style.max_size = Size { width: LengthPercentageAuto::length(width), height: LengthPercentageAuto::length(space) };
            self.tree.nodes[k].cache.clear();
            let open = Size { width: AvailableSpace::MaxContent, height: AvailableSpace::MaxContent };
            compute_root_layout(&mut self.tree, NodeId::from(k), open);
            round_layout(&mut self.tree, NodeId::from(k));
            let size = self.tree.nodes[k].final_layout.size;
            let (w, h) = (size.width, size.height);
            let mut x = match anchor.x {
                AnchorX::Center => at.x + (at.w - w) / 2.0,
                AnchorX::End if !self.rtl => at.x + at.w - w,
                AnchorX::Start if self.rtl => at.x + at.w - w,
                _ => at.x,
            };
            let above = anchor.side == Side::Above || (anchor.side == Side::Either && at.y - h >= 0.0);
            let mut y = if above { at.y - h } else { at.y + at.h };
            if anchor.clamp {
                x = x.max(0.0).min((width - w).max(0.0)).max(0.0);
                y = y.max(0.0).min((height - h).max(0.0)).max(0.0);
            }
            let parent_hidden = self.items[k].parent.is_some_and(|p| self.frames[p].hidden);
            self.compose(k, x, y, parent_hidden);
        }
    }
}

struct ProbeMeasurer;

impl Measurer for ProbeMeasurer {
    fn measure(&mut self, _text: usize, mode: Mode, width: f32, scale: f32) -> Metrics {
        let w = if matches!(mode, Mode::Undefined | Mode::MinContent) { 120.0 * scale } else { width };
        Metrics { width: w, height: 20.0 * scale, first_baseline: 15.0, last_baseline: 15.0, last_line_end: 40.0, longest_line: 120.0, lines: 1, rtl: false }
    }

    fn range(&self, _text: usize, width: f32, scale: f32, from: usize, to: usize) -> [f32; 4] {
        [from as f32 * 8.0 * scale, 0.0, (to - from) as f32 * 8.0 * scale, if width > 0.0 { 20.0 } else { 0.0 }]
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn lb_probe(width: f32, rtl: i32) -> f32 {
    let base = Style { position: Position::Relative, align_items: AlignItems::STRETCH, flex_shrink: 0.0, ..Style::DEFAULT };
    let mut items: Vec<Item> = Vec::new();
    let push = |items: &mut Vec<Item>, kind: Kind, style: Style, parent: Option<usize>| {
        let i = items.len();
        items.push(Item::new(kind, style, parent));
        if let Some(p) = parent {
            items[p].children.push(i);
        }
        i
    };
    let root = push(&mut items, Kind::Box, Style { size: Size { width: Dimension::length(width), height: Dimension::auto() }, ..base.clone() }, None);
    let row = push(&mut items, Kind::Box, Style { flex_direction: taffy::FlexDirection::Row, flex_wrap: taffy::FlexWrap::Wrap, ..base.clone() }, Some(root));
    let text = push(&mut items, Kind::Text, Style { flex_grow: 1.0, flex_shrink: 1.0, ..base.clone() }, Some(row));
    let trailer = push(&mut items, Kind::Text, Style { position: Position::Absolute, ..base.clone() }, Some(row));
    items[text].trail = Some(trailer);
    items[text].fit = if rtl > 1 { 0.5 } else { 0.0 };
    let grid = push(
        &mut items,
        Kind::Box,
        Style { display: Display::Grid, grid_template_columns: vec![max_content(), fr(1.0)], ..base.clone() },
        Some(root),
    );
    push(&mut items, Kind::Text, Style { grid_column: Line { start: line(1), end: line(2) }, ..base.clone() }, Some(grid));
    push(&mut items, Kind::Text, Style { grid_column: Line { start: line(2), end: line(3) }, ..base.clone() }, Some(grid));
    let alt = push(&mut items, Kind::Alt, base.clone(), Some(root));
    push(&mut items, Kind::Text, base.clone(), Some(alt));
    let solve = push(&mut items, Kind::Solve, base.clone(), Some(root));
    let a = push(&mut items, Kind::Text, base.clone(), Some(solve));
    let b = push(&mut items, Kind::Text, base.clone(), Some(solve));
    let menu = push(&mut items, Kind::Box, Style { position: Position::Absolute, ..base.clone() }, Some(root));
    items[menu].anchor = Some(Anchor { node: text, range: Some((0, 1)), x: AnchorX::End, side: Side::Either, clamp: true });
    items[b].when = Some(Cond::Size { left: Operand::Width, op: Op::Gt, right: Operand::Constant, factor: 1.0, value: 100.0 });
    let refs = vec![Ref { target: a, prop: Prop::MaxW, terms: vec![RefTerm { node: Some(text), prop: Prop::W, factor: 1.0 }], offset: 0.0 }];
    let rels = vec![Rel {
        container: solve,
        terms: vec![RelTerm { node: Some(b), var: Var::L, free: 0, coef: 1.0 }, RelTerm { node: Some(a), var: Var::R, free: 0, coef: -1.0 }],
        constant: -8.0,
        op: 1,
        strength: -1.0,
    }];
    let n = items.len();
    let roots = items[0].children.clone();
    let mut engine = Engine::new(items, &roots, refs, rels, vec![0; n], 0.0, Some(width), None, rtl != 0, ProbeMeasurer);
    engine.layout();
    engine.mark_dirty(text);
    engine.layout();
    engine.frames[0].h + engine.frames[text].x
}
