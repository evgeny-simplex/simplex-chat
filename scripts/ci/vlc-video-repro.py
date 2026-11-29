import ctypes
import os
import sys
import time
from ctypes import CFUNCTYPE, POINTER, Structure, byref, c_char, c_char_p, c_int, c_uint, c_uint32, c_void_p

GUARD = 65536
GUARD_BYTE = 0xA5
FRAMES = 5
TIMEOUT = 20


class Track(Structure):
    _fields_ = [("codec", c_uint32), ("original_fourcc", c_uint32), ("id", c_int), ("type", c_int), ("profile", c_int), ("level", c_int), ("details", c_void_p)]


class VideoTrack(Structure):
    _fields_ = [("height", c_uint), ("width", c_uint), ("sar_num", c_uint), ("sar_den", c_uint), ("frame_rate_num", c_uint), ("frame_rate_den", c_uint), ("orientation", c_int)]


LOCK = CFUNCTYPE(c_void_p, c_void_p, POINTER(c_void_p))
UNLOCK = CFUNCTYPE(None, c_void_p, c_void_p, POINTER(c_void_p))
DISPLAY = CFUNCTYPE(None, c_void_p, c_void_p)
SETUP = CFUNCTYPE(c_uint, POINTER(c_void_p), POINTER(c_char), POINTER(c_uint), POINTER(c_uint), POINTER(c_uint), POINTER(c_uint))
CLEANUP = CFUNCTYPE(None, c_void_p)

vlc_lib, video, mode, size_source = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
args = sys.argv[5:]
os.environ["VLC_PLUGIN_PATH"] = os.path.join(vlc_lib, "vlc", "plugins")
libvlc = ctypes.CDLL(os.path.join(vlc_lib, "libvlc.dylib" if sys.platform == "darwin" else "libvlc.so"))
signatures = {
    "libvlc_new": (c_void_p, [c_int, POINTER(c_char_p)]),
    "libvlc_media_new_path": (c_void_p, [c_void_p, c_char_p]),
    "libvlc_media_add_option": (None, [c_void_p, c_char_p]),
    "libvlc_media_tracks_get": (c_uint, [c_void_p, POINTER(POINTER(POINTER(Track)))]),
    "libvlc_media_tracks_release": (None, [POINTER(POINTER(Track)), c_uint]),
    "libvlc_media_player_new_from_media": (c_void_p, [c_void_p]),
    "libvlc_video_set_callbacks": (None, [c_void_p, LOCK, UNLOCK, DISPLAY, c_void_p]),
    "libvlc_video_set_format_callbacks": (None, [c_void_p, SETUP, CLEANUP]),
    "libvlc_media_player_play": (c_int, [c_void_p]),
    "libvlc_media_player_stop": (None, [c_void_p]),
    "libvlc_media_player_release": (None, [c_void_p]),
    "libvlc_media_release": (None, [c_void_p]),
    "libvlc_release": (None, [c_void_p]),
}
for name, (restype, argtypes) in signatures.items():
    getattr(libvlc, name).restype = restype
    getattr(libvlc, name).argtypes = argtypes

argv = (c_char_p * len(args))(*(a.encode() for a in args))
instance = libvlc.libvlc_new(len(args), argv)
media = libvlc.libvlc_media_new_path(instance, video.encode())
if mode == "preview":
    libvlc.libvlc_media_add_option(media, b":start-paused")
player = libvlc.libvlc_media_player_new_from_media(media)

state = {"size": None, "frame": 0, "buffer": None, "overwritten": 0, "passed": None}


def track_size():
    tracks = POINTER(POINTER(Track))()
    count = libvlc.libvlc_media_tracks_get(media, byref(tracks))
    videos = []
    for i in range(count):
        t = tracks[i].contents
        if t.type == 1 and t.details:
            v = ctypes.cast(t.details, POINTER(VideoTrack)).contents
            videos.append((v.width, v.height))
    if count:
        libvlc.libvlc_media_tracks_release(tracks, count)
    return videos[0] if len(videos) == 1 and videos[0][0] > 0 and videos[0][1] > 0 else None


def on_setup(opaque, chroma, width, height, pitches, lines):
    ctypes.memmove(chroma, b"RV32", 4)
    state["passed"] = (width[0], height[0])
    w, h = width[0], height[0]
    if size_source == "track":
        found = track_size()
        if found:
            w, h = found
    width[0], height[0] = w, h
    pitches[0] = w * 4
    lines[0] = h
    size = pitches[0] * lines[0]
    state["size"] = (w, h, size)
    state["buffer"] = ctypes.create_string_buffer(bytes([GUARD_BYTE]) * (size + GUARD))
    return 1


def on_cleanup(opaque):
    pass


def on_lock(opaque, planes):
    planes[0] = ctypes.addressof(state["buffer"])
    return None


def on_unlock(opaque, picture, planes):
    pass


def on_display(opaque, picture):
    state["frame"] += 1
    w, h, size = state["size"]
    raw = ctypes.string_at(ctypes.addressof(state["buffer"]) + size, GUARD)
    overwritten = sum(1 for b in raw if b != GUARD_BYTE)
    if overwritten:
        last = max(i for i, b in enumerate(raw) if b != GUARD_BYTE)
        state["overwritten"] = max(state["overwritten"], last + 1)


callbacks = (SETUP(on_setup), CLEANUP(on_cleanup), LOCK(on_lock), UNLOCK(on_unlock), DISPLAY(on_display))
libvlc.libvlc_video_set_callbacks(player, callbacks[2], callbacks[3], callbacks[4], None)
libvlc.libvlc_video_set_format_callbacks(player, callbacks[0], callbacks[1])
libvlc.libvlc_media_player_play(player)
deadline = time.monotonic() + TIMEOUT
wanted = 1 if mode == "preview" else FRAMES
while state["frame"] < wanted and time.monotonic() < deadline:
    time.sleep(0.05)
if mode == "play":
    time.sleep(3)
print(f"mode={mode} size_source={size_source} args={args} passed={state['passed']} buffer={state['size']} frames={state['frame']} bytes_written_past_buffer={state['overwritten']}", flush=True)
libvlc.libvlc_media_player_stop(player)
libvlc.libvlc_media_player_release(player)
libvlc.libvlc_media_release(media)
libvlc.libvlc_release(instance)
