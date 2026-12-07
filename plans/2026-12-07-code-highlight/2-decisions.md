# Code highlighting in messages: decisions

The owner's decisions.

## Scope

### D1. Code in messages is highlighted
- Decision: code in messages is highlighted in the iOS, Android and desktop apps. It is a step of the roadmap of the Claude plugin, which the owner set as the goal of this session.
- Dates: 2026-11-11, the request; 2026-12-06, the goal.
- Places: the SimpleX group of an earlier Claude Code session, item 169; the SimpleX group of this session, item 38729.
- Note: diffs of Claude's edits, sent while Claude works, are another step of the roadmap.
- Shapes: U1, U2, U3, R1, R2, R3, R6

## Look

### D2 (Q2). GitHub's colours
- Decision: code is coloured in GitHub's colours: its code colours for comments, keywords, types, strings and numbers, and its green and red for added and removed diff lines; one set for light themes and one for dark themes. Option A of the colour question, mockups [1-03](images/1-03-colours-light.svg), [1-04](images/1-04-colours-dark.svg) and [1-07](images/1-07-ios.svg).
- Date: 2026-12-07
- Place: the decision page of this plan.
- Background: a contrast ratio is the relative luminance of the lighter of two colours, text and background, divided by that of the darker one, each plus 0.05; it is 1:1 for two equal colours and 21:1 for black on white. The accessibility guidelines (WCAG, level AA) require at least 4.5:1 for normal text and 3:1 for large text. In GitHub's colours, the lowest ratio on the default card colours is 3.4:1, for removed diff lines on dark cards; comments are 3.7:1 to 4.7:1, dimmer by design.
- Shapes: R1, R4
