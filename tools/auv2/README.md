# Intel AUv2 Logic GUI resize guard

This is a small local patch to pinned clap-wrapper commit
`c3a2531a5e66572b4246fc64271e2103d0de37bb`, using Apple's
AudioUnitSDK tag `AudioUnitSDK-1.3.0` and C++20. Source plugin is
`target/bundled/nord-plugin.clap` (Intel x86_64).

The original AU passed `auval -v aumu gWrp clAd` and produced sound in Logic
Pro 12.3.1, but the GUI visibly flickered and displayed a clipped panel.
The patch avoids redundant `setFrame` -> CLAP `set_size` callbacks; it does
NOT establish the root cause of every rendering or sizing problem.

Runner `NORD_STAGE4_012_AUV2_GUI_RESIZE_GUARD_BUILD_COMMIT.sh` verifies the
pinned source and cache, builds only `nord_plugin_as_auv2`, and stages a
signed candidate beside the original release. It does NOT replace the
installed Audio Unit or quit Logic. Native Logic GUI acceptance remains
required before promotion. This is a local commit only, no automatic push.
