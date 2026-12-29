// Pure refresh-cadence and disk-sampling policy for desktop widgets.
#pragma once

#include "ui/widget_registry.h"
#include "shell/media_snapshot.h"

#include <windows.h>

namespace jinc {

inline bool PlaybackNeedsPaint(const MediaSnapshot* before, const MediaSnapshot& next)
{
    if (!before || before->active != next.active)
        return true;
    if (!next.active)
        return false;
    return next.timeline.playing || next.state == MediaPlaybackState::Playing || TimelineChanged(before->timeline, next.timeline) ||
           before->state != next.state || before->sessionId != next.sessionId || before->title != next.title || before->artist != next.artist ||
           before->artwork != next.artwork || before->artworkVersion != next.artworkVersion || before->lyrics != next.lyrics ||
           before->canPlayPause != next.canPlayPause;
}

inline bool WidgetNeedsMinuteRefresh(WidgetKind kind) { return WidgetReads(kind, WidgetFeed::Minute); }

inline bool ShouldSampleDisk(bool sampledOnce, ULONGLONG nowMs, ULONGLONG lastSampleMs, ULONGLONG intervalMs = 30000)
{
    return !sampledOnce || (nowMs - lastSampleMs) >= intervalMs;
}

} // namespace jinc
