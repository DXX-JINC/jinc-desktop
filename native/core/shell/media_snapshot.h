// What the media session watcher (shell/media_session.h) hands the UI thread: the session the
// now-playing entry follows, as the card shows it. One immutable copy per change.
#pragma once

#include "icon_image.h"
#include "shell/local_lyrics.h"
#include "shell/media_timeline.h"

#include <cstdint>
#include <memory>
#include <string>

namespace jinc {

struct MediaSnapshot {
    bool active = false; // a session to show: the entry is on the bar
    std::wstring sessionId, appId, appName, title, artist, album;
    MediaPlaybackState state = MediaPlaybackState::Closed;
    MediaTimeline timeline;
    std::shared_ptr<const LocalLyrics> lyrics;
    const std::wstring& Subtitle(int64_t position) const {
        return lyrics ? lyrics->At(position-timeline.startUs,artist) : artist;
    }
    bool canPlayPause = false, canNext = false, canPrevious = false, canSeek = false;
    std::shared_ptr<const IconImage> artwork; // the album art, square; null: none
    uint64_t artworkVersion = 0;              // changes with the picture
    int sessionIndex = 0, sessionCount = 0;   // among the sessions shown (MediaCommand::NextSession)

    bool CanSeek() const { return canSeek && timeline.Seekable(); }
};

// What the card asks of the session. Seek carries the position (microseconds from the track's start).
enum class MediaCommand { PlayPause, Next, Previous, Seek, NextSession, ActivateApp };

} // namespace jinc
