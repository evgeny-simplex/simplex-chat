# Questions

## Q1. Are reactions of contributors and moderators named?

D1 names roster members (contributors, moderators and admins) and shows reactions to subscribers as counts.
The two parts differ for a reaction of a roster member.

- (a) Recommended. Every reaction reaches members other than owners as a count, the reactions of owners and
  roster members included.
  - One rule for relays and apps.
  - The list of who reacted is shown to owners only.
- (b) Reactions of roster members are named to every member; reactions of subscribers reach them as counts.
  - The relay chooses the form by the sender's role.
  - The apps show a list of named members and a count of the others.
  - A reaction made before a promotion stays unnamed.

Rules shaped: R1, R4.

## Q2. When do relays stop naming reactions to released apps?

Released apps drop a reaction forwarded as the channel. They cannot show a reaction without its sender.

- (a) Recommended. From the relay release, relays forward reactions as the channel to every member other than owners.
  - Users of released apps do not see new reactions of others in channels until they update.
  - In released apps, counts of earlier reactions stay as they are, also when those reactions are removed.
  - Subscribers stay anonymous also to anyone who keeps a released app.
- (b) Relays name reactions to members with released apps until most apps are updated.
  - Anyone with a released app sees who reacts during that time.
  - It needs a chat protocol version, unless this change ships in the release that first ships version 23:
    released apps have version 22.

Rules shaped: R6.

## Q3. What do counts show on posts sent before a subscriber joined?

History sent to a new subscriber has no reactions.
A removal reaches the subscriber without its sender, so the subscriber removes one received reaction of that kind,
also when it never received the removed one.

- (a) Recommended. Accept it, and state in the user guide that counts on posts from before the join can be lower
  than the reactions they have.
  - Nothing added.
- (b) History has one reaction without sender for each reaction on each post it sends.
  - Counts in history are exact, and later removals match.
  - History grows by up to one element per reaction per post.
- (c) The relay sends a removal without sender only to members that were in the channel when the reaction was added.
  - Counts of reactions after the join are exact; earlier ones are not shown.
  - The relay compares each recipient's join time with the time of each removed reaction,
    and builds each recipient's body from the removals it receives.

Rules shaped: R3.
