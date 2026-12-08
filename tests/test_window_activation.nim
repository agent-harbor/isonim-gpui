## macOS: the window a launch opens is ACTIVE and its application FRONTMOST.
##
## Build & run (macOS, a live unlocked GUI session, a WINDOWED shim):
##   nim c -r -d:gpuiBackend --path:../isonim/src \
##     -d:gpuiShimPath=<…/libgpui_nim_shim.windowed.dylib> \
##     tests/test_window_activation.nim
##
## WHY. A bare executable launched from a shell is not brought to the front
## by macOS. Unless the application activates itself, its window opens
## behind the frontmost application with no key window, and no key reaches
## it until a user clicks it. The shim activates the application once the
## window opens, as macOS applications do (`gpui_app.rs`, `cx.activate`).
## Measured before that change on m3 (macOS 26.5.1): real key events posted
## to the window's process were dropped, and the frontmost application stayed
## the one that was frontmost before the launch.
##
## WHAT IS ASSERTED, from two independent readers:
##   * the shim's own `gpui_window_is_active` for the launched window, polled
##     on the event loop's tick until it holds or the window's deadline;
##   * the window server's frontmost application (`lsappinfo front`, read in
##     a child process) is THIS process.
## The second is not the first restated: it is the operating system's answer
## about which application receives the keyboard, read outside the process.
##
## On Linux and Windows the shim does not activate anything — the window
## manager decides focus there — so this file is macOS-only and refuses to
## build elsewhere rather than passing vacuously.
##
## MOCKS: none. A real window, a real window server.

import std/[os, osproc, strutils, times, unittest]

import isonim_gpui/bindings

when not defined(macosx):
  {.error: "test_window_activation is macOS-only: it asserts what the " &
           "window server reports about the frontmost application.".}
when not defined(gpuiBackend):
  {.error: "test_window_activation needs -d:gpuiBackend and a shim built " &
           "with `--features gpui-backend`: without a window there is " &
           "nothing to activate.".}

const
  TickMs = 200
  WithinMs = 5_000      ## the window has this long to become active
  BackstopMs = 15_000   ## the loop quits on its own after this

var
  started: float
  activeAtMs = -1
  frontPid = -1
  frontRead = false

proc frontmostPid(): int =
  ## The pid of the window server's frontmost application, or -1.
  let (asn, c1) = execCmdEx("lsappinfo front")
  if c1 != 0 or asn.strip.len == 0: return -1
  let (info, c2) = execCmdEx("lsappinfo info -only pid " & asn.strip)
  if c2 != 0: return -1
  # `"pid"=12345`
  let i = info.rfind('=')
  if i < 0: return -1
  try: parseInt(info[i + 1 .. ^1].strip) except ValueError: -1

proc tick() {.cdecl.} =
  let elapsed = int((epochTime() - started) * 1000)
  let win = gpui_launch_window_id()
  if activeAtMs < 0 and win != 0 and gpui_window_is_active(win) == 1:
    activeAtMs = elapsed
  if activeAtMs >= 0 and not frontRead:
    frontPid = frontmostPid()
    frontRead = true
  if frontRead or elapsed > WithinMs:
    gpui_quit()

proc builder(root: GpuiElement) {.cdecl.} =
  gpui_set_tick(TickMs, tick)

suite "macOS: a launched window is active and its application frontmost":
  test "the window becomes active and this process is frontmost":
    gpui_quit_after_ms(BackstopMs)
    started = epochTime()
    gpui_launch("window activation".cstring, 640.0, 400.0, builder)
    echo "WINDOW-ACTIVATION: active after ", activeAtMs, " ms; frontmost pid ",
      frontPid, "; this pid ", getCurrentProcessId()
    check activeAtMs >= 0
    check activeAtMs <= WithinMs
    check frontPid == getCurrentProcessId()
