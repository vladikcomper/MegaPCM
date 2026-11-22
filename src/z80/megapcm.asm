
; ==============================================================================
; ------------------------------------------------------------------------------
; Mega PCM 2.2
; ------------------------------------------------------------------------------
; (c) 2023-2026, Vladikcomper
; ------------------------------------------------------------------------------

; ------------------------------------------------------------------------------
; Naming conventions:
;
; - `SomeLabel_EXX` - routine expects alternative regiters
;	(`exx` must be executed before calling or jumping to it)
; - `SomeLabel_EXAF` - routine expects af and af' to be swapped
;	(`ex af, af'` must be run before calling or jumping)
; - `SomeLabel_EXHL` - routine expects hl and de to be swapped
;	(`ex de, hl` must be run before calling or jumping)
; - `SomeLabel_EXHLA` - routine expects hl' and de' to be swapped
;	(`exx : ex de, hl : exx` must be run before calling or jumping)
; - `SomeLabel_DI` - routine expects interrupts to be disabled
;	(`di` must be executed before calling or jumping to it)
; - `SomeLabel_NR` - routine is a NO RETURN
;	(it fully resets stack and currently running loop)
; ------------------------------------------------------------------------------

	include	'vars.asm'
	include	'count-space.asm'		; helpers for counting free bytes
	include	'trace.asm'			; trace support for Z80VM
	include	'set-bank.defs.asm'		; set bank module defs
	include	'waste-cycles.defs.asm'		; waste cycles module defs
	include	'loop-pcm.defs.asm'		; normal mode playback macros for PCM streams
	include	'loop-dpcm.defs.asm'		; normal mode playback macros for DPCM streams
	include	'loop-pcm-turbo.defs.asm'	; "Turbo" mode playback macros for PCM streams
	include	'loop-dpcm-turbo.defs.asm'	; "Turbo" mode playback macros for DPCM streams

; ------------------------------------------------------------------------------

	device	NOSLOT64K

; ------------------------------------------------------------------------------
; Exported symbols and equates
; ------------------------------------------------------------------------------

	; Exported RAM variables
	export	DriverReady
	export	CommandInput
	export	VolumeInput
	export	SFXVolumeInput
	export	PanInput
	export	SFXPanInput
	export	LoopId
	export	ActiveSamplePitch
	export	VBlankActive
	export	CalibrationApplied
	export	CalibrationScore_ROM
	export	CalibrationScore_RAM
	export	LastErrorCode

	; Exported program locations
	export	SampleTable

	; Exported constants
	export	COMMAND_STOP
	export	COMMAND_PAUSE
	export	LOOP_IDLE
	export	LOOP_PAUSE
	export	LOOP_PCM
	export	LOOP_PCM_TURBO
	export	LOOP_DPCM
	export	LOOP_DPCM_TURBO
	export	LOOP_CALIBRATION
	export	TYPE_NONE
	export	TYPE_PCM
	export	TYPE_PCM_TURBO
	export	TYPE_DPCM
	export	TYPE_DPCM_TURBO
	export	TYPE_DPCM_HQ
	export	TYPE_DPCM_HQ_TURBO
	export	ERROR__UNKNOWN_COMMAND

; ------------------------------------------------------------------------------
; Fast-call routines (for use with RST)
; ------------------------------------------------------------------------------

	; RST 00h - `Waste21Cycles`
	org	00h

	; NOTE: This is later overwritten for `waste21Cycles` macro by `CycleWaster_Init`
	di				; disable interrupts
	im	1			; interrupt mode 1
	jp	InitDriver

	; RST 08h - `SetBank` routine
	; RST 10h - `SetBank2` routine
	orgAndCount	08h
	include	'set-bank.asm'		; bank-switching routines

	; RST 30h - `ProcessCommandInput` routine
	orgAndCount	30h
	include	'process-command-input.asm'

	; RST 38h - Standard VBlank handler
	orgAndCount	38h
	include	'vblank.asm'

; ------------------------------------------------------------------------------
; Modules
; ------------------------------------------------------------------------------

	include 'process-command-input-2.asm'
	include	'play-sample.asm'
	include	'loop-dpcm-common.asm'

; ------------------------------------------------------------------------------
; Mega PCM loops (Part 1)
; ------------------------------------------------------------------------------

	include	'loop-idle.asm'
	include	'loop-pause.asm'
	include	'loop-pcm.asm'
	include	'loop-dpcm-turbo.asm'

; ------------------------------------------------------------------------------
; Mega PCM buffers and tables (aligned on 256-byte boundaries)
; ------------------------------------------------------------------------------

	alignAndCount	100h

; --------------------------------
; 256-byte playback ring buffer
; --------------------------------

SampleBuffer:
	ds	100h, 0

	; Playback loops use high byte of `SampleBuffer` offset for
	; an insane optimization, where its value is used for "readahead full" check
	; This value cannot be <=2 of PCM loops and <=3 for DPCM loops.
	; It acts as a safe boundary between "read ahead" and "current playback" pointers.
	; For DPCM, "read ahead" pointer is also 1 byte behind and it pushes
	; 2 samples per "read ahead" iteration, which makes values <= 3 trigger edge cases.
	assert	(SampleBuffer>>8) == 5

; -------------------------
; DPCM decode tables
; -------------------------

DPCMTables:
	; NOTE: Both tables are dynamically filled by `LoadDPCMTable_DI`
	ds	100h, 0	; nibble 0 table
	;ds	100h, 0	; nibble 1 table (overwritten, see below)

	; NOTE: Space for nibble 1 table is reused by init routine and calibration loop.
	; They can be safely trashed after initialization.
	include	'init.asm'
	include	'loop-calibration.asm'
	align	100h

	assert $-DPCMTables = 200h

; -----------------
; Sample table
; -----------------

SampleInput:
	ds	sSampleInput, 0		; special dynamic sample slot (sample 80h)

SampleTable:				; slots >=81h
	; This table must be appended by the driver loader.
	ds	sSampleInput*7Fh, 0
SampleTable_End:

	; Sample table's base offset (including the dynamic sample) must be
	; a multiple of 400h for an insane optimization
	assert	((SampleInput>>8) % 4) == 0

; -----------------
; Volume tables
; -----------------

VolumeTables:
	include	'volume-tables.asm'

; ------------------------------------------------------------------------------
; Cycle waster (aligned on 256-byte boundary)
; ------------------------------------------------------------------------------

	align	100h

	include	'waste-cycles.asm'

; ------------------------------------------------------------------------------
; Mega PCM loops (Part 2)
; ------------------------------------------------------------------------------

	include	'loop-pcm-turbo.asm'
	include	'loop-dpcm.asm'


; ------------------------------------------------------------------------------
; Dumping the data ...
; ------------------------------------------------------------------------------

	; Report remaining free bytes in the driver
	assert $ <= Stack_Boundary
	dsAndCount Stack_Boundary-$	; count free bytes until stack boundary
	ReportFreeBytes

	; Dumps final assembled code to the OUTPATH
	savebin	OUTPATH, 0, 2000h

	; Dumps trace data to TRACEPATH
	TraceDataSave TRACEPATH
