# The picture experiment on the iPhone

The Swift runner of the picture experiment (plans/2026-12-28-sandbox-experiment.md)
is compiled only with the condition `PICTURE_BENCH`:
apps/ios/SimpleXChat/PictureExperiment.swift and PictureExperimentPixels.swift in the framework that links the core,
so that the core's `chat_bench_*` functions, called by no other code, are linked and exported,
and apps/ios/Shared/PictureExperimentApp.swift, which starts it when the app is launched with `-experiment-out`.
The UI test `PictureExperimentUITests` of the target Tests iOS launches it and receives its results.
The app starts the core by `haskell_init` of apps/ios/SimpleXChat/hs_init.c, and the runner writes the arguments
that it passed to `hs_init_with_rtsopts`, read by the runtime's `getFullProgArgv`, as `DEVICE rts_options`.

## Files

| File | Use |
|---|---|
| webp-sources.sh | the WebP sources, which ImageIO does not encode on iOS: the runner's pixels as PPM, `cwebp -q 75` of the libwebp submodule, the animated WebP assembled as the Kotlin runner does, and manifest.txt naming the encoder |
| webp-sources/main.swift | the tool of webp-sources.sh, compiled with apps/ios/SimpleXChat/PictureExperimentPixels.swift |
| build.sh | the scheme SimpleX Picture Experiment built for testing in Release with `PICTURE_BENCH`, the WebP sources copied into SimpleX.app/PictureExperimentSources; for iphoneos, unsigned SimpleX.ipa and PictureExperimentUITests.ipa, built with Xcode 26.3 when the runner has it |
| simulator.sh | the UI test in a new iPhone 17 simulator with the operations of `PICTURE_EXPERIMENT_OPERATIONS`, the conditions, seed, repeat, deadline and encryption of testspec.yml and its peak-memory launches of those operations, within 180 minutes; then scripts/ci/picture-experiment.py with `--strict`, whose tables go to the job summary |
| testspec.yml | the Device Farm test spec: the groups' launch, which starts no group after 3600 s, then the 42 peak-memory launches, within 72 minutes |

## CI

The workflow ios-sim, with the inputs:

| Input | Runs |
|---|---|
| `picture_experiment` | the experiment's operations, such as `send,row,preview,anim`, in the simulator with the simulator's core built at -O0, as simulator.sh runs them; the artifact `picture-experiment-simulator` |
| `picture_experiment_ipa` | the iOS core built by Nix as for the App Store, or reused from an earlier run with the same sources, and the artifact `picture-experiment-ios`: SimpleX.ipa, PictureExperimentUITests.ipa, testspec.yml and xcode.txt; as the only input, without the simulator's core and the scripted test |
| `cores_branch` | the branch whose earlier runs built the cores to reuse, such as `ep/sandbox-experiment-ios`; empty for this branch |

```sh
gh workflow run ios-sim.yml --ref <branch> -f picture_experiment=send,row,preview,anim -f picture_experiment_ipa=true -f cores_branch=ep/sandbox-experiment-ios
gh workflow run ios-sim.yml --ref <branch> -f picture_experiment_ipa=true
```

The iOS core's name is the hash of its sources before any build of the job,
so that a run with both inputs, whose simulator core build generates files in cbits,
finds the core of a run with `picture_experiment_ipa` alone.
The Nix build of the iOS core builds GHC 9.14.2 from source: in a run of its own on 29 Dec it took 2 h 40 min,
GHC 1 h 41 min of them; after the simulator's run on 28 Dec, the job's limit of 360 minutes stopped it at 3 h 26 min.
In a run with `picture_experiment_ipa`, that build has 350 minutes;
a core built before the job's limit is uploaded before the Device Farm build, and the next run uses it.
The Device Farm build with that core took 18 min.

## Device Farm

A run of type `XCTEST_UI` on the Apple iPhone 14, with these uploads:

| Upload type | File |
|---|---|
| `IOS_APP` | SimpleX.ipa |
| `XCTEST_UI_TEST_PACKAGE` | PictureExperimentUITests.ipa |
| `XCTEST_UI_TEST_SPEC` | testspec.yml |

The test spec runs on the host `macos_tahoe` with Xcode 27, the only host of Device Farm for iOS 27,
which the iPhone 14 runs since December 2026; the apps are built with Xcode 26.3.
That host's `xcodebuild` splits an argument at its spaces, so the test spec selects the UI test
by `OnlyTestIdentifiers` in the `.xctestrun` file, in place of `-only-testing` with the target "Tests iOS".

The test spec passes the parameters as `TEST_RUNNER_PICTURE_EXPERIMENT_<NAME>`:
`OPERATIONS`, `CONDITIONS`, `SEED`, `REPEAT`,
`DEADLINE` (the seconds from the start of the groups' launch after which it starts no group, and ends with its END line),
`ENCRYPTED` (1: the pictures of row, full and anim are stored encrypted, as master's apps store received files,
and both sides decrypt them),
`MEMORY` (launches of one measurement each, separated by commas, after the groups' launch and with the sources it made;
a peak-memory launch that makes a source fails)
and `MINUTES` (the time after which the UI test starts no launch and stops waiting).
The UI test starts the groups' launch first, then the peak-memory launches,
and passes the parameters to the app as `-experiment-<name> <value>`, `DEADLINE` to the groups' launch, `ENCRYPTED` to every launch,
with `-experiment-out`, a file in the app's Documents,
and `-experiment-stream`, the port on the loopback interface on which the UI test receives the results.

Artifacts, in the job's customer artifacts:

| File | Contents |
|---|---|
| experiment.txt | the `EXPERIMENT` lines of all launches, in order |
| attachments | the results file of each launch, attached by the UI test |
| app-documents | the app's Documents, copied by devicectl when the host allows it |
| xcodebuild.log | the output of the test run |

## Durations

The test spec's matrix in the simulator, with the simulator's core built at -O0, on 29 Dec (ios-sim run 52540472467):

| Part | Minutes |
|---|---|
| 42 peak-memory launches | 12.5, of them 8.5 in the 14 of send |
| 56 groups: 23 send, 17 row, 8 preview, 8 anim | 93.3: send 61.8, row 16.4, anim 9.8, preview 5.3 |
| of the groups: pauses of 3 s; energy blocks, 24 s per group of 4 sides and 13 to 16 s per anim group | 2.8; 12.3 |
| the UI test | 105.9 |

With the test spec's deadline and the peak-memory launches after the groups, on 30 Dec (ios-sim run 52619063224),
the groups' launch ran 29 of its 56 groups in 61 min from the UI test's start, as master's send is slow with the -O0 core,
the 42 peak-memory launches of two operations each took 15 min, and the UI test 76 min.

The groups of row, preview and anim end at the lengths of their blocks, at the caps of the stopping rule
and, for anim, at the frame times, so the iPhone takes them about as the simulator does: 31.5 min with 1 repeat.
Master's send takes 4 to 90 s in the simulator, as its core is built at -O0.
With the desktop core's send times, master 1.6 to 2.3 s and the sandbox 0.9 to 1.5 s, 20 of each,
a send group takes about 76 s: 21 groups and 2 repeats take 29 min, and 42 min at two thirds of that speed.
Under little, on the efficiency cores, send may take up to 7 min more.
So the groups take an estimated 60 to 80 min on the iPhone.

The iPhone's run stays within 85 minutes of Device Farm's `deviceMinutes.total`:

| Part | Minutes |
|---|---|
| the part of the total outside the metered minutes: total minus metered minutes of the project's 8 earlier iOS runs | 6.2 to 8.3 |
| install and pre_test, and the installation of both apps by xcodebuild, estimated | 2 |
| the groups' launch: no group starts after `DEADLINE`, and the last one ends within about 3 min | 60 to 63 |
| the 42 peak-memory launches after it, about 8 s each, estimated | 6 |
| post_test, estimated | 1 |
| total | 75 to 80 |

The UI test ends its launches at the latest after the 72 minutes of `MINUTES`,
so the run takes at most 83.3 minutes with the largest part outside the metered minutes observed.
The groups that the deadline leaves out are the last of the shuffled order, the repeats first;
the results state their number in `DEVICE deadline_reached`.
The run's execution timeout is at least 90 minutes.
