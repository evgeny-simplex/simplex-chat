use taffy::prelude::*;
use taffy::style::Direction;

#[unsafe(no_mangle)]
pub extern "C" fn lb_probe(width: f32, rtl: i32) -> f32 {
    let direction = if rtl != 0 { Direction::Rtl } else { Direction::Ltr };
    let mut tree: TaffyTree<bool> = TaffyTree::new();
    let image = tree
        .new_leaf(Style {
            direction,
            size: Size { width: percent(0.3), height: auto() },
            aspect_ratio: Some(1.5),
            margin: Rect { left: length(0.0), right: length(4.0), top: length(0.0), bottom: length(0.0) },
            ..Style::default()
        })
        .unwrap();
    let text = tree
        .new_leaf_with_context(
            Style {
                direction,
                flex_grow: 1.0,
                flex_shrink: 1.0,
                flex_basis: length(0.0),
                min_size: Size { width: length(0.0), height: auto() },
                max_size: Size { width: percent(0.84), height: auto() },
                align_self: Some(AlignItems::FLEX_START),
                ..Style::default()
            },
            true,
        )
        .unwrap();
    let meta = tree
        .new_leaf(Style {
            direction,
            position: Position::Absolute,
            inset: Rect { left: auto(), right: length(10.0), top: auto(), bottom: length(6.0) },
            size: Size { width: auto(), height: length(16.0) },
            ..Style::default()
        })
        .unwrap();
    let row = tree
        .new_with_children(
            Style {
                direction,
                position: Position::Relative,
                flex_direction: FlexDirection::Row,
                justify_content: JustifyContent::SPACE_BETWEEN,
                padding: Rect { left: length(8.0), right: length(0.0), top: length(0.0), bottom: length(0.0) },
                gap: Size { width: length(4.0), height: length(4.0) },
                ..Style::default()
            },
            &[image, text, meta],
        )
        .unwrap();
    let root = tree
        .new_with_children(
            Style {
                direction,
                flex_direction: FlexDirection::Column,
                align_items: AlignItems::STRETCH,
                size: Size { width: length(width), height: auto() },
                ..Style::default()
            },
            &[row],
        )
        .unwrap();
    let layout = |tree: &mut TaffyTree<bool>| {
        tree.compute_layout_with_measure(
            root,
            Size { width: AvailableSpace::Definite(width), height: AvailableSpace::MaxContent },
            |inputs, _id, context, style| {
                taffy::compute_leaf_layout(inputs, style, |_, _| 0.0, |known, available| match context {
                    None => Size::ZERO,
                    Some(_) => Size {
                        width: known.width.unwrap_or(match available.width {
                            AvailableSpace::Definite(w) => w,
                            _ => 120.0,
                        }),
                        height: 20.0,
                    },
                })
            },
        )
        .unwrap();
    };
    layout(&mut tree);
    tree.mark_dirty(text).unwrap();
    layout(&mut tree);
    tree.layout(root).unwrap().size.height + tree.layout(text).unwrap().location.x
}
