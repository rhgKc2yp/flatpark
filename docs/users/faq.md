---
description: Frequently asked questions about FlatPark, Flathub, updates, toolchains and permissions.
order: 8
---

# FAQ

## Why are some apps listed on FlatPark even though they are already available on Flathub?

We list apps when a third-party Flathub package is outdated, broken or missing
features, or when the developer asks us to. See
[apps also on Flathub](../reference/flathub-overlap.md) for the reason in each case.

## Is FlatPark intended only for vibe-coded apps?

No. Apps are judged by what they do, not how they were written; the same
[listing policies](../project/policies.md#vibe-coded-apps) apply to all apps.

## Can I report issues directly to upstream developers, or should I report them to FlatPark first?

Report problems to [FlatPark](troubleshooting.md#reporting-a-problem) first,
unless the package is developer-approved and the issue is in the app itself.
We pass confirmed app bugs upstream; see the [listing policies](../project/policies.md)
for support routing.

## How does FlatPark differ from Flathub?

FlatPark is an independent Flatpak remote that packages official upstream
releases, updates them automatically and keeps apps on the latest runtime.
See [how FlatPark relates to Flatpak and Flathub](../project/about.md#how-it-relates-to-flatpak-and-flathub).

## What happens when an application already on FlatPark is later published on Flathub?

It normally stays on FlatPark unless its developer asks for removal.
See [apps that arrived on Flathub later](../reference/flathub-overlap.md#arrived-on-flathub-later).

## How does FlatPark deliver application updates so quickly, and how does its automated update system work?

FlatPark checks releases twice a day or receives instant notifications through
[publish-action](../developers/publish-action.md). It automatically pins the
new download's checksum and size, checks that it unpacks and publishes it
if the check passes; see [updates](updates.md#how-new-versions-arrive).

## How does FlatPark's integration with mise enable IDEs and coding agents to use development toolchains inside the sandbox?

Apps with mise can install and select their own tool versions per app or
project, and run them inside the sandbox without extra permissions.
See [tools inside an app with mise](mise.md).

## Are FlatPark's runtimes kept up to date, and how does FlatPark handle runtime upgrades across its entire catalog?

Yes, all affected apps move to the latest runtime together, with automatic
checks on every app and hands-on tests by stack. See
[runtime updates](updates.md#runtimes-move-together) and
[batch changes](../reviewers/batch-changes.md).

## What is gate (formerly flatpark-spawn), and how does it differ from flatpak-spawn when executing commands on the host system?

Unlike explicit `flatpak-spawn --host` calls, gate lets an app use host tools
as though they were available inside its sandbox. It is experimental and lets
the app run any host command as you; see [Parkland](https://github.com/flatpark/parkland#flatpark-extras)
and [host command permissions](override.md#common-cases).

## What is rpak, and what improvements does it offer over standard Flatpak?

rpak is a compatible wrapper around Flatpak with parallel installer downloads,
automatic cleanup, diagnostics and experimental support for newer runtimes.
See [using rpak](rpak.md).

## Why are some applications available on FlatPark but difficult to publish on Flathub?

The projects have different listing policies: FlatPark accepts community
packages of official vendor downloads without prior consent, subject to its
listing requirements and the developer's right to remove them. See
[listing policies](../project/policies.md) and
[Flathub's closed submissions](../packagers/finding-apps.md#flathubs-closed-submissions).

## Why are some features of my apps unavailable or not working, and how can I configure additional permissions or other settings to enable them?

Optional permissions are off by default, and some features cannot work in
the sandbox; check the app's page for available settings and limitations.
See [flatpak override](override.md), the [permission store](permission-store.md)
and [troubleshooting](troubleshooting.md).
