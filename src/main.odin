package rpc

import "core:os"
import "core:fmt"
import "core:time"
import "core:sys/posix"
import "core:path/filepath"

main :: proc() {
    if len(os.args) == 1 {
        fmt.eprintfln("Usage: %s <tty path>", filepath.base(os.args[0]))
        os.exit(1)
    }
    path := os.args[1]

    tty_dev, open_err := os.open(path, {.Read, .Write}) // implicit O_NOCTTY
    if open_err != nil {
        fmt.eprintfln("Error opening tty file %s: %s", path, os.error_string(open_err))
        os.exit(1)
    }
    defer os.close(tty_dev)
    fd := os.fd(tty_dev)

    if !os.is_tty(tty_dev) {
        fmt.eprintln("Device is not a serial device")
        os.close(tty_dev)
        os.exit(1)
    }
    flags := posix.fcntl(posix.FD(fd), .GETFL)
    assert(posix.fcntl(posix.FD(fd), .SETFL, flags | posix.O_NONBLOCK) != -1, "failed to set nonblocking")

    stdin_flags := posix.fcntl(posix.FD(0), .GETFL)
    assert(posix.fcntl(posix.FD(0), .SETFL, stdin_flags | posix.O_NONBLOCK) != -1, "failed to set stdin nonblocking")

    orig_tty := tty_set_raw_mode(posix.FD(fd))
    defer posix.tcsetattr(posix.FD(fd), .TCSAFLUSH, &orig_tty)
    orig_stdin := stdin_set_raw_mode()
    defer posix.tcsetattr(posix.STDIN_FILENO, .TCSAFLUSH, &orig_stdin)

    buf: [1024]u8
    for {
        {
            nbytes, rerr := os.read(tty_dev, buf[:])
            if rerr != nil && rerr != os.Platform_Error.EWOULDBLOCK && rerr != os.Platform_Error.EAGAIN {
                fmt.eprintln("Error reading from device:", os.error_string(rerr))
                break
            }
            if rerr == nil && nbytes == 0 do break
            fmt.print(string(buf[:nbytes]))
        }
        {
            nbytes, rerr := os.read(os.stdin, buf[:])
            if rerr != nil && rerr != os.Platform_Error.EWOULDBLOCK && rerr != os.Platform_Error.EAGAIN {
                fmt.eprintln("Error reading from stdin:", os.error_string(rerr))
                break
            }
            if rerr == nil && nbytes == 0 do break // named pipe or something?

            nwritten, werr := os.write(tty_dev, buf[:nbytes])
            if werr != nil {
                fmt.eprintln("Failed to write to device:", os.error_string(werr))
                break
            }
            assert(nwritten == nbytes, "partial write")
        }

        

        time.sleep(10 * time.Millisecond)
    }
}

// see https://viewsourcecode.org/snaptoken/kilo/02.enteringRawMode.html

@(require_results)
tty_set_raw_mode :: proc(fd: posix.FD) -> (orig: posix.termios) {
    posix.tcgetattr(posix.FD(fd), &orig)
    t := orig
    t.c_iflag -= {.IGNBRK, .BRKINT, .PARMRK, .ISTRIP, .INLCR, .IGNCR, .ICRNL, .IXON}
    t.c_oflag -= {.OPOST} // pass received bytes through unmodified
    t.c_lflag -= {.ECHO, .ECHONL, .ICANON, .ISIG, .IEXTEN}
    posix.tcsetattr(posix.FD(fd), .TCSAFLUSH, &t)
    return orig
}

@(require_results)
stdin_set_raw_mode :: proc() -> (orig: posix.termios) {
    // allow stdin to be passed correctly, this is needed for whatever reason
    posix.tcgetattr(posix.STDIN_FILENO, &orig)
    stdin := orig
    stdin.c_lflag -= {.ICANON, .IEXTEN}
    stdin.c_lflag -= {.ECHO}
    stdin.c_iflag -= {.ICRNL, .IXON}
    stdin.c_oflag -= {.OPOST}
    posix.tcsetattr(posix.STDIN_FILENO, .TCSAFLUSH, &stdin)
    return orig
}
