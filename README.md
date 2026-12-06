# Apple Lisa Emulator

A from-scratch emulator of the Apple Lisa line (Lisa 1, 1983, and Lisa 2 / Macintosh XL, 1984), running Lisa OS 3.1 and the Lisa Office System 7/7.

## Status

Spec phase. Design spec: [`docs/design-spec.md`](docs/design-spec.md)

## House conventions

Follows the Pre-1990 Emulation Campaign doctrine: spec before code, Python first (Go/C fallback only if speed binds), from-scratch emulation (no wrappers), macOS/Linux targets, and [C]/[S]/[TBD] confidence marks in the spec.

## Software assets and licensing

- Lisa OS 3.1 source is public via the Computer History Museum (Apple Academic License Agreement, released January 2023). It is used as *documentation only* and is not redistributed in this repo.
- ROM and disk images committed here are for development and regression testing only, and are presumed abandonware; rights-holders who object can open an issue and the image will be removed promptly.
