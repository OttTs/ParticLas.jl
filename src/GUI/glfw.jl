#=
Minimal GLFW bindings (direct ccalls into GLFW_jll)

GLFW.jl is not used: it stores callbacks as Julia closures, which trimming does not support.
No Julia callbacks are needed anyway: Dear ImGui's GLFW backend (C++) handles all input.
=#
const GLFW_FOCUSED = Cint(0x00020001)
const GLFW_RESIZABLE = Cint(0x00020003)
const GLFW_AUTO_ICONIFY = Cint(0x00020006)
const GLFW_RED_BITS = Cint(0x00021001)
const GLFW_GREEN_BITS = Cint(0x00021002)
const GLFW_BLUE_BITS = Cint(0x00021003)
const GLFW_REFRESH_RATE = Cint(0x0002100F)
const GLFW_CONTEXT_VERSION_MAJOR = Cint(0x00022002)
const GLFW_CONTEXT_VERSION_MINOR = Cint(0x00022003)
const GLFW_OPENGL_FORWARD_COMPAT = Cint(0x00022006)
const GLFW_OPENGL_PROFILE = Cint(0x00022008)
const GLFW_OPENGL_CORE_PROFILE = Cint(0x00032001)

struct GLFWvidmode
    width::Cint
    height::Cint
    redBits::Cint
    greenBits::Cint
    blueBits::Cint
    refreshRate::Cint
end

function glfwInit()
    Sys.islinux() && ccall(:setenv, Cint, (Cstring, Cstring, Cint), "XLOCALEDIR", "/usr/share/X11/locale", 0)
    return ccall((:glfwInit, libglfw), Cint, ())
end
glfwTerminate() = ccall((:glfwTerminate, libglfw), Cvoid, ())
glfwWindowHint(hint, value) = ccall((:glfwWindowHint, libglfw), Cvoid, (Cint, Cint), hint, value)
glfwCreateWindow(width, height, title, monitor) = ccall((:glfwCreateWindow, libglfw), Ptr{Cvoid},
    (Cint, Cint, Cstring, Ptr{Cvoid}, Ptr{Cvoid}), width, height, title, monitor, C_NULL)
glfwDestroyWindow(window) = ccall((:glfwDestroyWindow, libglfw), Cvoid, (Ptr{Cvoid},), window)
glfwMakeContextCurrent(window) = ccall((:glfwMakeContextCurrent, libglfw), Cvoid, (Ptr{Cvoid},), window)
glfwSwapInterval(interval) = ccall((:glfwSwapInterval, libglfw), Cvoid, (Cint,), interval)
glfwWindowShouldClose(window) = ccall((:glfwWindowShouldClose, libglfw), Cint, (Ptr{Cvoid},), window) != 0
glfwSetWindowShouldClose(window, value) =
    ccall((:glfwSetWindowShouldClose, libglfw), Cvoid, (Ptr{Cvoid}, Cint), window, value)
glfwPollEvents() = ccall((:glfwPollEvents, libglfw), Cvoid, ())
glfwSwapBuffers(window) = ccall((:glfwSwapBuffers, libglfw), Cvoid, (Ptr{Cvoid},), window)
glfwGetPrimaryMonitor() = ccall((:glfwGetPrimaryMonitor, libglfw), Ptr{Cvoid}, ())
glfwGetVideoMode(monitor) =
    unsafe_load(ccall((:glfwGetVideoMode, libglfw), Ptr{GLFWvidmode}, (Ptr{Cvoid},), monitor))

function glfwGetFramebufferSize(window)
    width, height = Ref{Cint}(0), Ref{Cint}(0)
    ccall((:glfwGetFramebufferSize, libglfw), Cvoid, (Ptr{Cvoid}, Ref{Cint}, Ref{Cint}), window, width, height)
    return Int(width[]), Int(height[])
end

"""
    @gc_safe expr

Run `expr` (a ccall that may block, e.g. waiting for events or vsync) in a GC-safe region, so that
a garbage collection started by the simulation threads does not have to wait for the GUI thread.
`expr` must not run any Julia code (no Julia callbacks).
"""
macro gc_safe(ex)
    quote
        local state = ccall(:jl_gc_safe_enter, Int8, ())
        try
            $(esc(ex))
        finally
            ccall(:jl_gc_safe_leave, Cvoid, (Int8,), state)
        end
    end
end

"""
    create_window(title; fullscreen, resolution)

Open a window with an OpenGL 3.3 core context: borderless fullscreen on the primary monitor
or a window with `resolution` = (width, height) pixels.
"""
function create_window(title::String; fullscreen::Bool, resolution::NTuple{2, Int})
    glfwInit() == 1 || error("GLFW could not be initialized")
    glfwWindowHint(GLFW_CONTEXT_VERSION_MAJOR, 3)
    glfwWindowHint(GLFW_CONTEXT_VERSION_MINOR, 3)
    glfwWindowHint(GLFW_OPENGL_PROFILE, GLFW_OPENGL_CORE_PROFILE)
    glfwWindowHint(GLFW_OPENGL_FORWARD_COMPAT, 1)
    window = if fullscreen
        # "Windowed fullscreen": a fullscreen window with the monitor's current video mode
        monitor = glfwGetPrimaryMonitor()
        mode = glfwGetVideoMode(monitor)
        glfwWindowHint(GLFW_RED_BITS, mode.redBits)
        glfwWindowHint(GLFW_GREEN_BITS, mode.greenBits)
        glfwWindowHint(GLFW_BLUE_BITS, mode.blueBits)
        glfwWindowHint(GLFW_REFRESH_RATE, mode.refreshRate)
        glfwWindowHint(GLFW_AUTO_ICONIFY, 0) # stay visible when another window gets the focus
        glfwCreateWindow(mode.width, mode.height, title, monitor)
    else
        glfwWindowHint(GLFW_RESIZABLE, 0)
        glfwCreateWindow(resolution[1], resolution[2], title, C_NULL)
    end
    window == C_NULL && error("Could not create a window with OpenGL 3.3")
    glfwMakeContextCurrent(window)
    return window
end

"""Windows: wait until the desktop compositor (DWM) has composed the next frame of the screen."""
dwm_flush() = ccall((:DwmFlush, "dwmapi"), Clong, ())

"""
    set_timer_resolution(fine::Bool)

Request a 1 ms timer resolution on Windows while the window is open (frame pacing with `sleep`).
"""
function set_timer_resolution(fine::Bool)
    Sys.iswindows() || return nothing
    if fine
        ccall((:timeBeginPeriod, "winmm"), UInt32, (UInt32,), 1)
    else
        ccall((:timeEndPeriod, "winmm"), UInt32, (UInt32,), 1)
    end
    return nothing
end
