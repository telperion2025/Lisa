# M0 Steps 5-9 — Lisa OS 3.1 source map (evidence notes)

Date: 2026-12-06
Scope: roadmap steps 5-9 (map OS source to hardware/register/driver facts).
Source inspected: `images/source/Lisa_Source/LISA_OS/` (CHM Lisa OS 3.1 source; not kept in the repo, download it from https://info.computerhistory.org/apple-lisa-code and unpack it there). This is an implementation/reference map; do not copy Apple source into emulator code.

Method (minute detail):
- Located candidate files with `rg` over `images/source/Lisa_Source/LISA_OS/`.
- Read key routines/constants directly with line-numbered excerpts.
- Cross-checked against RM248/HW-manual findings already recorded in `docs/research/hardware-notes.md`.

## Step 5 — Map Lisa OS boot unit -> hardware register touches

### Key files
- `images/source/Lisa_Source/LISA_OS/OS/SOURCE-STARTUP.TEXT.unix.txt` — Pascal-level startup/init (config, MMU setup calls, boot-device selection).
- `images/source/Lisa_Source/LISA_OS/OS/source-starasm1.text.unix.txt` — low-level startup asm: `PROG_MMU`, `SET_DOMAIN`, `VERSN_PROM` (reads prom version), context-bit touches.
- `images/source/Lisa_Source/LISA_OS/OS/source-LDASM.TEXT.unix.txt` — loader asm: `INITMMUTIL` / `DO_AN_MMU` MMU programming path, trap6 setup, setup-bit/context-bit/register programming.
- `images/source/Lisa_Source/LISA_OS/OS/source-LDEQU.TEXT.unix.txt` — loader/boot equates (boot id/version, device types, prom entry points).
- `images/source/Lisa_Source/LISA_OS/OS/source-LOADER.TEXT.unix.txt` — loader main.
- `images/source/Lisa_Source/LISA_OS/LIBHW/LIBHW-DRIVERS.TEXT.unix.txt` / `LIBHW/libhw-MACHINE.TEXT.unix.txt` — hardware equates and MMU access routines.

### Boot-device / prom-touch evidence
- `SOURCE-STARTUP.TEXT.unix.txt`:
  - `adr_bootdev = $1b3;   {adr of boot prom record of boot device}` (line ~198)
  - `FIND_BOOT` reads boot device via `poker := pointer(adr_bootdev);` and maps boot-device code to slot/chan/dev (lines ~1278-1335). It distinguishes twiggy (`cd_twiggy`), sony (`cd_sony`), parallel/profile (`cd_paraport`), internal disk (`cd_intdisk`) based on `iomodel`.
  - calls `PROG_MMU(index, domain, 1, oscontext);` and `SETMMU(...)` (MMU setup during startup).
- `source-LDEQU.TEXT.unix.txt`:
  - `ldr_version equ $850` (boot tracks version)
  - `boot_id equ $AAAA` (legit boot block marker)
  - `dev_sony equ 2` (sony device type)
  - `prof_entry equ $fe0090 ;read profile utility`
  - `twig_entry equ $fe0094 ;read twiggy utility`
- `source-starasm1.text.unix.txt`:
  - `prom_sn equ $fe3ffc` and `VERSN_PROM` reads `prom_sn` (boot prom version number).
  - context-bit MMIO touches in `SET_DOMAIN`: `$FCE00A/$FCE008/$FCE00E/$FCE00C` (seg1/seg2 on/off).

### M0 assessment for step 5
Mapped at file/symbol level with concrete register/address touches for boot-device record ($1B3), prom version ($FE3FFC), profile/twiggy prom entry points ($FE0090/$FE0094), and MMU/context register setup invoked during boot/startup. Still TBD: full boot-ROM-to-OS handoff register sequence (needs ROM/source cross-read of boot block loader path in ROM and `source-LOAD1/LOADER` detail).

## Step 6 — Map Lisa OS MMU setup -> SORG/SLIM encodings

### Key files
- `images/source/Lisa_Source/LISA_OS/LIBHW/libhw-MACHINE.TEXT.unix.txt` — `ReadMMU`/`WriteMMU` routines (explicit MMU register access protocol).
- `images/source/Lisa_Source/LISA_OS/LIBHW/LIBHW-DRIVERS.TEXT.unix.txt` — MMU equates (`MMURoutine=$F4000`, `SetUpSet=IOSpace+$E010`, `SetUpReset=IOSpace+$E012`).
- `images/source/Lisa_Source/LISA_OS/OS/source-LDASM.TEXT.unix.txt` — `initmmutil` and `do_an_mmu` (actual MMU programming algorithm).
- `images/source/Lisa_Source/LISA_OS/OS/source-starasm1.text.unix.txt` — `PROG_MMU` trap6 path and `SET_DOMAIN` context-bit programming.
- `images/source/Lisa_Source/LISA_OS/OS/SOURCE-MMPRIM2.TEXT.unix.txt`, `source-MMASM.TEXT.unix.txt` — memory/move primitives (supporting).

### Concrete MMU evidence (from OS source)

#### libhw-MACHINE.TEXT.unix.txt (ReadMMU/WriteMMU)
- Segment index transformed: `SWAP D0; ADD.L D0,D0; AND.L #$00FE0000,D0` (segment into bits 23..17), then `ADD.L #$8000,D0` => MMU register base.
- Limit register read/written at `(A0)`; origin at `8(A0)`.
- Only low 12 bits used: `AND.W #$0FFF,D1/D2`.
- Setup protocol: `TST.B SetUpSet` before MMU reg access, `TST.B SetUpReset` after.
- Access done by copying a small routine to `MMURoutine` ($F4000 per DRIVERS) and JSRing there; interrupts disabled around operation.

#### LIBHW-DRIVERS.TEXT.unix.txt
- `MMURoutine .EQU $F4000`
- `SetUpSet .EQU IOSpace+$E010`
- `SetUpReset .EQU IOSpace+$E012`

#### source-LDASM.TEXT.unix.txt (initmmutil / do_an_mmu)
- Constants:
  - `next_mmu equ $20000` (offset between MMUs/segments)
  - `ctbit1on/off = iommu+$E00A/$E008`, `ctbit2on/off = iommu+$E00E/$E00C`
  - `setupon = iommu+$E010`, `setupoff = iommu+$E012`
  - `sorg equ $8008`, `slim equ $8000`
  - `mmunotmem equ $700` (threshold: access <= mmunotmem means non-real-memory origin adjustment)
  - `mmuseglen equ $DB+mmureadwrite` (16KB+5 pages, R/W)
  - `safeplace equ $7800` (where setup can be turned on safely)
- Algorithm (from comments/code):
  - locate SMT[index,domain], select domain via context bits
  - loop: setup off -> enable ints briefly -> ints off -> setup on
  - if stack access and length==0 then length=$100; origin = origin+length-hw_adjust; length = length-1
  - else length = twos_comp(length)
  - if access <= mmunotmem then origin += physical-byte-0 page base
  - write `slim` then `sorg` (`move.w d3,(a2)` to slim, `move d2,8(a2)` to sorg)
  - restore domain / RTE

#### source-starasm1.text.unix.txt
- `SET_DOMAIN` touches context bits `$FCE00A/$FCE008/$FCE00E/$FCE00C` according to domain bit0/bit1.
- `PROG_MMU` dispatches to `do_an_mmu` via `trap #6`.

### Cross-check vs RM248/manual (step 1/2)
- Matches RM248/manual: SORG at +8, SLIM at +0; segment<<17 addressing; SETUP $E010/$E012; context bits $E008/$E00A/$E00C/$E00E; 12-bit origin/limit fields.
- Adds OS-grounded semantics: stack-length adjustment, twos-complement limit conversion, non-real-memory origin offset by `prom_byte0` page, and setup-on only in safe code region.

### M0 assessment for step 6
Substantially mapped with direct source evidence. Remaining refinement: extract exact `mmureadwrite`/stack-access constant values from equates and document full access-control encoding table used by OS (ties to step 1 TBD).

## Step 7 — Map Sony floppy driver -> sector layout constants

### Key files
- `images/source/Lisa_Source/LISA_OS/OS/SOURCE-SONY.TEXT.unix.txt` — Sony disk driver (Pascal/high-level request flow).
- `images/source/Lisa_Source/LISA_OS/OS/SOURCE-SONYASM.TEXT.unix.txt` — Sony low-level asm (present; not fully extracted in this pass).
- `images/source/Lisa_Source/LISA_OS/OS/source-LDEQU.TEXT.unix.txt` — boot/loader device constants (`dev_sony=2`, etc.).
- `images/source/Lisa_Source/LISA_OS/LIBHW/LIBHW-DRIVERS.TEXT.unix.txt` — Sony driver HW hooks.

### Evidence gathered
- `SOURCE-SONY.TEXT.unix.txt` shows block-oriented Sony driver interface (`block`, `blkno`, bad-block handling, `extdevrec_ptr^.fs_strt_blok`, request/control block structures, `USE_HDISK(configptr)` for sector-header handling).
- `source-LDEQU.TEXT.unix.txt`: `dev_sony equ 2`; boot/prom read entries for sony/profile/twiggy exist in boot path.
- `LIBHW/LIBHW-DRIVERS.TEXT.unix.txt` contains Sony interrupt/driver entry points (file present; detailed constant extraction pending).

### M0 assessment for step 7
File map complete; key block-level behavior identified. **Not yet closed for “sector layout constants”** (GCR/nibble/sector/track/side/encoding constants) — next read should focus on `SOURCE-SONYASM.TEXT.unix.txt` and any Sony format tables/equates in OS/LIBHW for sector headers, sectors-per-track, bytes/sector, address marks.

## Step 8 — Map Twiggy driver -> command set

### Key files
- `images/source/Lisa_Source/LISA_OS/OS/source-twiggy.text.unix.txt` — Twiggy driver.
- `images/source/Lisa_Source/LISA_OS/OS/source-LDEQU.TEXT.unix.txt` — `twig_entry equ $fe0094`.
- `images/source/Lisa_Source/LISA_OS/LIBHW/LIBHW-DRIVERS.TEXT.unix.txt` — driver/interrupt hooks (TWIGGY refs found in OS).

### Evidence gathered
- Twiggy present as distinct boot/device path (`dev_twiggy`/boot selection in STARTUP, `twig_entry` in loader equates).
- `source-twiggy.text.unix.txt` exists (large driver source) but command opcodes/sequence constants were not extracted in this pass.

### M0 assessment for step 8
File map complete; boot-path linkage identified. **Command-set constant extraction pending** (read `source-twiggy.text.unix.txt` for command IDs, status bits, motor/step/head/select sequences, error codes).

## Step 9 — Map Profile/Widget driver -> parallel-port protocol

### Key files
- `images/source/Lisa_Source/LISA_OS/OS/SOURCE-PROFILEASM.TEXT.unix.txt` — Profile low-level asm (parallel interface protocol).
- `images/source/Lisa_Source/LISA_OS/OS/source-PROFILE.TEXT.unix.txt` — Profile driver (high-level).
- `images/source/Lisa_Source/LISA_OS/OS/source-PROF.TEXT.unix.txt` — Profile support.
- `images/source/Lisa_Source/LISA_OS/OS/SOURCE-HDISK.TEXT.unix.txt` — hard disk abstraction.
- `images/source/Lisa_Source/LISA_OS/OS/source-LDEQU.TEXT.unix.txt` — `prof_entry equ $fe0090`.

### Evidence gathered
- Boot/startup selects profile/parallel port path (`cd_paraport`, profile prom entry in LDEQU).
- PROFILEASM/PROFILE/HDISK sources are present in OS; parallel-port command/handshake details not yet extracted in this pass.

### M0 assessment for step 9
File map complete; boot linkage identified. **Protocol constant extraction pending** (read PROFILEASM for command bytes, status bits, VIA/parallel handshakes, block transfer sequence, Widget-vs-Profile differences).

## Summary / next concrete extraction targets

Completed now (evidence-backed):
- Step 5: boot/MMU/prom-entry touchpoints mapped to specific OS files/symbols/addresses.
- Step 6: MMU register programming protocol and SORG/SLIM/setup/context behavior mapped with direct source evidence.
- Steps 7-9: driver source files and boot linkages mapped; detailed command/format constants still to extract.

Next pass (same milestone, to close 5-9 fully):
1. Extract `SOURCE-SONYASM.TEXT.unix.txt` constants (sectors/track, bytes, GCR/nibble tables, header format).
2. Extract `source-twiggy.text.unix.txt` command/status constants and sequencing.
3. Extract `SOURCE-PROFILEASM.TEXT.unix.txt` parallel-port command/status/handshake sequence and Widget differences.
4. Add extracted constants to `hardware-notes.md` Q3-Q5/Q8 as evidence.

## Detailed extracts added during pass

### Sony (step 7) — SOURCE-SONYASM.TEXT.unix.txt equates (selected)
- `DISKCMD .EQU 1` ; $81=RWTS CMD, $83=SEEK, $85=CLR INT STAT
- `DISKPARM .EQU 3` ; 0=READ,1=WRITE,2=UNCLAMP,3=FORMAT,4=VERIFY
- `DISKDRIV .EQU 5` ; 0=TOP, $80=BOTTOM
- `DISKHEAD .EQU 7` ; 0-1
- `DISKSEC  .EQU 9` ; 0-12, FORMATTED 2:1 INTERLEAVE
- `DISKTRAK .EQU $B`; 0-79, 0 IS OUTSIDE
- `DISKCNFM .EQU $F`; FORMAT CONFIRMATION BYTE
- `DISKERR  .EQU $11`; NON-ZERO MEANS ERROR ON INTERRUPT
- `DISKFLG  .EQU $13`; SINGLE/DOUBLE SIDED
- `DISKSKING .EQU $19`; $FF WHEN BUSY SEEKING OR PARKING
- `DISKIN   .EQU $41`; NON-ZERO MEANS DISK IS IN DRIVE
- `DISKSTAT .EQU $5F`; INTERRUPT SOURCE
- `DISKB2   .EQU $B9`; ENDING DATA BITSLIP ERROR COUNT
- `DISKCS   .EQU $95`; CHECKSUM ERROR COUNT
- `DISKHDR  .EQU $3E8`; offset to header
- `DISKDATA .EQU $400`; offset to data
- `SNYSNGL  .EQU 800` ; # OF BLOCKS PER SIDE ON SONY DISK
- `CLRISTAT .EQU $85`; CLEAR INT MASK CMD
- `ENBLDRV  .EQU $86`; ENABLE INT CMD
- command table: INITDISK, INTERRUPT

Notes: confirms Sony 80 tracks (0-79), 2 heads, sectors 0-12, 2:1 interleave, 800 blocks/side. Still need full format/header/encoding from SONYASM.

### Twiggy (step 8) — source-twiggy.text.unix.txt (Pascal) initial evidence
- Bad block dir sectors 0 and 13 (`WRITE_BBDIR (13)` / `WRITE_BBDIR (0)`; reads 0 then 13).
- Spare track/index 68; sector remap on spare track.
- `timtrkerr = $1A` (timing track not present).
- `num_sectors_left`, `rwts_data.sector` sequencing; read/write/verify flows present.
- Needs low-level command/status opcode extraction (likely in asm/driver layer / ROM routines; `twig_entry equ $fe0094`).

### Profile/Widget (step 9) — initial evidence
- `prof_entry equ $fe0090` (LDEQU).
- Startup selects `cd_paraport` for profile path; profile driver files present (`SOURCE-PROFILEASM.TEXT.unix.txt`, `source-PROFILE.TEXT.unix.txt`, `SOURCE-HDISK.TEXT.unix.txt`).
- Needs PROFILEASM protocol extraction (command bytes, status, VIA parallel handshake).

### Twiggy (step 8) — additional command/status evidence (source-twiggy.text.unix.txt)
- RWTS/command codes: `goaway=$89` (disable twiggy command), `enabstat=$86`, `clristat=$85`, `seek=$83`, `excmd=$81` (execute twiggy RWTS command read/write), `nulcmd=$80`.
- RWTS operation codes: `readcmd=0`, `writecmd=1`, `clampcmd=9`, `unclampcmd=2`, `formatcmd=3`.
- Error codes/constants: `read_err=$17`, `write_err=$18`, `timtrkerr=$1A` (timing track not present), `premenderr=658`, `vfyerr=659`.
- Bad-block/remap: bad-block directory sectors 0 and 13; spare track index 68; remap table entries (sectors 1-12 / 14-17).
- Interface: uses `interrupt_data_type` / `rwts_data` with fields incl. cmd/err/sector; calls `START_RWTS`, `START_WRITE`, `FINISH_READ`, `STATUS_REQ`.

### Profile/Widget (step 9) — additional protocol evidence (SOURCE-PROFILEASM.TEXT.unix.txt)
- VIA/port: `PORTA .EQU $78`; reads/writes via `PORTA(A4)`, sets DDR (`DDRA`), reads IRA (`IRA(A4)`).
- Timing/constants: `RDTIME=$000C0000` (~8s), `RSPTIME=$0050` (~0.5ms), `COUNTLIMIT=100`.
- Errors: `BADRSP=ROMERRBASE+82` (bad response), `HD_ERR=ERRBASE+4` (hard error from profile status), `FMTERR=618` (Widget wrong format).
- State machine labels (command/handshake flow): `NEW_CMD`, `MULTI_CMD`, `RD_NEXT`, `WRT_NEXT`, `WRT_STATUS`, `FMTCMD`, `RD_STATUS`, `READLP` (reads header/status bytes), extra handshake `HS` for spare-table update.
- Control block offsets include `HWSTATUS`, `REMAP_INTERLEAVE`, `COMMAND_BUFFER`, `CHECKSUM`, `ASM_STATE`, sector/block fields.
- Confirms Profile/Widget parallel-port command+handshake protocol implemented in PROFILEASM; full byte-level command set still to enumerate from command buffer encoding.

### Step 5 addendum (boot/prom)
- Boot block id/version: `boot_id=$AAAA`, `ldr_version=$850`; prom entries `prof_entry=$FE0090`, `twig_entry=$FE0094`; prom version at `$FE3FFC`.

## Closure status (M0 5-9)
- Step 5: **mapped** (boot-device/MMU/prom/register touchpoints evidenced). Remaining: full ROM->loader handoff trace.
- Step 6: **mapped/grounded** (register encoding + setup/context + programming algorithm evidenced; matches RM248/manual).
- Step 7: **mapped with key constants** (Sony cmds/params/geometry/offsets). Remaining: full GCR/header/format tables.
- Step 8: **mapped with key constants** (Twiggy RWTS cmds/status/errors/remap). Remaining: full low-level opcode/state-machine details.
- Step 9: **mapped with key constants** (Profile/Widget VIA/handshake/state machine/errors). Remaining: full command-buffer byte protocol and Widget-specific command values.

### Sony (step 7) — header/transfer evidence (SONYASM)
- Header buffer offset `DISKHDR=$3E8`, data offset $400; raw header/data pointers in config block.
- Header is copied as 24 bytes (`MOVEM.L D0-D5,(A0)` / reverse). Code manipulates header words via `MOVEP` (bit/byte packing) including backward link/data-used packing (`AND #$07FF,...`).
- Sector stepping logic uses side (top/bottom) and track increment/decrement with `TOPSIDE=0/BOTSIDE=1`.
- Full GCR/nibble decode tables not extracted in this pass (look further in SONYASM for decode tables / D5AA sync handling).

### Profile/Widget (step 9) — command/transfer details (PROFILEASM)
- Command buffer at `COMMAND_BUFFER (HWSTATUS+6)`, 6-byte command area (`CHECKSUM` follows). `CMD_BUF` also referenced.
- Read status: sets DDRA to input, reads 4 error status bytes from `IRA(A4)` into buffer.
- Header read: `RDHDR` reads 1st 8 bytes, then 3-byte qty, 3-byte qty, 1 byte, then 2-byte quantities via `READLP` (keeps running checksum).
- Widget header read (`RD_WHDR`) uses same READLP/checksum approach.
- Data read: fast loop processes bytes in groups (`MOVEQ #63,D2` etc) with tight timing note (14-21 CPU cycles between bytes).
- Data write: `WRDATA` writes 512 bytes as 4 bytes * 128 loops; `WR_WDATA` computes checksum on fly; widget/profile header write paths separated (`WRHDR` etc).
- Multi-block state machine includes read-next/write-next and spare-table update handshake.

Note: this is a protocol/structure map; exact 6-byte command field meanings should be fully enumerated from PROFILEASM command construction (next detailed pass if needed for M4).

### Profile/Widget (step 9) — command-byte encoding (PROFILEASM extract)
- `SEND_CMD`: command in `CMD_BUF` (type/len in byte0 low nibble; bytes follow; 1-byte checksum = ~sum sent to ORA). Parity checked via IFR bit 3.
- Multi-block I/O (`S50`): cmd `$26` (multi-block transfer request). `CMD_BUF[0]=$26`, `CMD_BUF[1]=command`, `CMD_BUF[2..]=command+sector`, block count overlaid at `CMD_BUF[2]`. Max 127 blocks per command.
  - Read command: `EXPECT_HS=$22`, next state `RD_NEXT`.
  - Write command: `EXPECT_HS=$23`, next state `WRT_NEXT`.
- Read-next state (`S51`): reads data then widget header (`RD_WHDR`), verifies checksum/header (`OKXFERNEXT`), increments `PSECTOR`, decrements `CXFERCNT`; on complete expects HS=1 and advances; on firmware non-fatal error reissues MULTI_CMD.
- Write-check state (`S53`): reads response; `$23` => continue WRT_NEXT (or complete with HS=$27), `$A3` => WRT_STATUS, other => bad response.
- Widget format/spare-table diag commands:
  - `S60`: `$120D` = diag command read spare table; expect HS `$0F`.
  - `S62`: `$160E` = diag command write spare table; `CMD_BUF+2=$F0783C1E` (fence); expect HS `$10`.
  - `S63`: writes 512-byte spare table, expects HS 6.
- Non-I/O requests routed to `FMTCMD` path.

This gives the concrete 6504/VIA-parallel protocol surface needed for M4 (command framing, handshake values, block transfer/checksum, spare-table format path).

### Sony (step 7) — block/track zone table (SONYASM)
- `SNYENDT/SNYENDB` table encodes variable sectors-per-track zones (GCR groupings) for 800/1600 block Sony disks. Entries (word,word) include:
  - top-side progression: `(15*256+12,0), (31*256+11,192), (47*256+10,368), (63*256+9,528), (79*256+8,672)`
  - bottom-side progression: `(64*256+8,800), (48*256+9,928), (32*256+10,1072), (16*256+11,1232), (0*256+12,1408)`
- Confirms 800 blocks/side and zone-varying sectors/track (12 down to 8 sectors/track ranges), matching Sony GCR variable-speed zones. Full decode routine is `LOOP2/FNDBLK` above table.

### Profile/Widget (step 9) — single-block command send (S3) details
- Sends 6 command bytes from `COMMAND_BUFFER` to `ORA(A4)` sequentially.
- Byte 4 (D0, 5th byte sent) is sector/low-bits remapped when `REMAP_INTERLEAVE` set: low 4 bits remapped via `INT1TAB` (Profile) or `INT2TAB` (Seagate), high 4 bits preserved.
- `INT1TAB/INT2TAB` both: `0,5,10,15,4,9,14,3,8,13,2,7,12,1,6,11` (9:1 interleave on top of 5:1).
- Read command (`COMMAND_BUFFER[0]==0`): next state read, `EXPECT_HS=2`. Write goes to WRT path.
- Bad-response handling: negative reply `$00` for Profile/Seagate, `$69` for Widget (`DRIVETYPE>=2`).

### Clarification (7/8 low-level boundary)
- Sony OS-side (`SONYASM`) handles block<->(track,side,sector) mapping, 24-byte header packing/unpacking, and command interface to I/O ROM/6504; it does **not** contain GCR nibble/sync tables. GCR encoding/decoding and disk-bitstream timing live on I/O ROM / controller side (see `images/roms/lisa_rom_collection/Lisa_IO_ROM_88_Sources.zip`, IO_ROM_88 listing).
- Twiggy low-level command execution similarly crosses ROM/firmware boundary (`twig_entry=$FE0094`, RWTS/interrupt structures in OS side). Full low-level opcodes/timing require ROM/firmware-side analysis.
