"""The C library from Python, with nothing to install. Copy this file, and libcomputer_use.dylib beside it."""

import base64
import ctypes
import json
import os
import pathlib
from typing import NamedTuple, Optional

READ, ASK, FULL = 0, 1, 2
OK = 1

_library = ctypes.CDLL(os.environ.get("COMPUTER_USE_LIBRARY") or str(pathlib.Path(__file__).with_name("libcomputer_use.dylib")))
_text = [ctypes.c_char_p, ctypes.c_size_t]
_number = ctypes.POINTER(ctypes.c_uint64)
_library.computer_use_open.argtypes = [*_text, ctypes.c_uint32, _number]
_library.computer_use_call.argtypes = [ctypes.c_uint64, *_text, *_text, _number]
_library.computer_use_answer.argtypes = [ctypes.c_uint64, ctypes.c_void_p, ctypes.c_size_t]
_library.computer_use_close.argtypes = [ctypes.c_uint64]
_library.computer_use_tools.argtypes = [ctypes.c_uint32, ctypes.c_void_p, ctypes.c_size_t]
_library.computer_use_tools.restype = ctypes.c_uint64
_library.computer_use_last_trap_msg.restype = ctypes.c_char_p


class Reply(NamedTuple):
    text: str
    refused: bool
    jpeg: Optional[bytes]


def _sized(words):
    data = words.encode()
    return data, len(data)


def _check(status):
    if status != OK:
        why = _library.computer_use_last_trap_msg() if status == 0 else None
        raise RuntimeError(f"computer_use: {why.decode() if why else status}")


def tools(mode=FULL):
    """The guide for a system prompt, and the tools with their JSON schemas."""
    room = ctypes.create_string_buffer(_library.computer_use_tools(mode, None, 0))
    _library.computer_use_tools(mode, room, len(room))
    return json.loads(room.raw)


def stop():
    """Stops the work of every session, from any thread, until go_on() or the person lets it go on."""
    _check(_library.computer_use_stop())


def go_on():
    _check(_library.computer_use_go_on())


class Session:
    """One piece of work. Use it from the main thread, or while an AppKit event loop runs there."""

    def __init__(self, name, mode=ASK):
        self._handle = ctypes.c_uint64()
        _check(_library.computer_use_open(*_sized(name), mode, self._handle))

    def call(self, tool, **given):
        length = ctypes.c_uint64()
        _check(_library.computer_use_call(self._handle, *_sized(tool), *_sized(json.dumps(given)), length))
        room = ctypes.create_string_buffer(length.value)
        _check(_library.computer_use_answer(self._handle, room, len(room)))
        said = json.loads(room.raw)
        return Reply(said["text"], said["refused"], base64.b64decode(said["jpeg"]) if "jpeg" in said else None)

    def close(self):
        _check(_library.computer_use_close(self._handle))

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.close()
