; SPDX-License-Identifier: Apache-2.0
; Copyright 2026 Johannes Möller, Syhra
; Sandfall for the Ensemble 1.2 / GeoWorks 1.28 profile (8086, NASM).
; Language: lang.inc is empty for German and holds "%define LANG_EN 1" for
; the English edition; build.sh writes it.
;
; Game (after the iPhone sand-block games such as "Sand Blast"):
;  * Three pieces lie on the tray at the right (blocks of BS x BS grains of
;    one colour). Pick one (click / keys 1 2 3), move it over the board
;    (drag / arrow keys) and let go (release / Space): it drops as sand.
;  * Sand falls straight down; when the cell below is taken it slides
;    diagonally down (sand_step). So the grains pile up to hills.
;  * A patch of one colour whose grains touch each other (also diagonally)
;    and reach from the left wall to the right wall disappears (find_clears);
;    the sand above falls down, which can clear more patches (chain).
;  * Nothing may stay above the red line: then the game is over.
;  * The board fills the window: grain size and tray follow the window size
;    (layout), the window can be maximized.
;
; Built on Sarkwo 1.2 (info dialog, help window, menus, high score file)
; and GeoMaler 1.0 (mouse grab while dragging, MSG_META_PTR, growing view,
; true colour detection from GEOS.INI) - see tools/postbuild.pl.
;
; UNVERIFIED ASSUMPTIONS (not covered by the SDK's ABI inventory):
;  * TimerSleep (kernel 184, AX = ticks) between the animation frames inside
;    the input handlers, as in Sarkwo and GeoArrows.
;  * GrSetAreaColor with AH = 80h takes RGB (AL red, BL green, BH blue), as
;    in GeoMaler; with 16-colour drivers the palette indices are used.
;  * UI exports 213 / 204 grab and release the mouse (GeoMaler, KIDSDRAW);
;    7Ah = MSG_META_PTR (confirmed in GeoMaler for GeoWorks 1.28).
;  * As in Snake, Sarkwo and GeoArrows the code resource is writable and
;    stays resident: the game variables live in CS-relative memory; the
;    grain arrays are in a locked memory block (MemAlloc, as in GeoMaler).
; ---------------------------------------------------------------------------
; Lesehilfe (deutsch, ergaenzt): Prozess und Vis-Objekt wie in Sarkwo: Der
; Prozess besitzt den Info-Dialog, das Spiel ist das Vis-Objekt
; (vis_class_table: Zeichnen, Expose, Tasten, Maus runter/hoch, Ziehen,
; Zeiger, Menue Neues Spiel). VIS_ENTER sichert DS:SI in V_ODS/V_OSI. Die
; Koerner liegen nicht in CS-Variablen, sondern in einem gesperrten
; Speicherblock (gseg/ghan, init_game): O_GRID ist das Feld (GW x GH Byte),
; O_SHOWN der zuletzt gemalte Stand, O_QUEUE die Warteschlange der
; Flutfuellung, O_OVL die Vorschau der gewaehlten Form ueber dem Feld.
; Zellwert: Bits 0..2 Farbe 1..6 (7 = weisses Blinken), Bit 3 dunkles Korn,
; C_MARK/C_SEEN die Merker der Abrechnung. Ablauf eines Zuges in drop: Form
; als Koerner ins Feld stempeln, settle laesst sie fallen, find_clears sucht
; Wand-zu-Wand-Flaechen, flash_clears laesst sie verschwinden, danach faellt
; der Sand erneut (Kette), bis nichts mehr wegfaellt.
; ---------------------------------------------------------------------------
%include "ensemble12.inc"
%include "lang.inc"
%define PROCESS_CLASS 0x40
%define FONT_TITLE 0x0202           ; Berkeley
%define FONT_UI    0x0A00           ; Bison
%define FONT_BERK  0x0202

; ---- board ----
%define GW     60                   ; grains across (10 blocks)
%define GH     80                   ; grains down
%define BS     6                    ; grains per block side
%define RL     20                   ; first row below the red line
%define NCELL  GW*GH
%define NSHAPE 16
%define MAXSTEP 600                 ; safety limit for one settling run

; ---- memory block (grain arrays) ----
%define O_GRID  0                   ; NCELL bytes: 0 empty, else cell value
%define O_SHOWN NCELL               ; NCELL bytes: value on the screen, FFh unknown
%define O_QUEUE 2*NCELL             ; NCELL words: flood fill queue
%define O_OVL   4*NCELL             ; RL*GW bytes: the piece above the board
%define BLKSIZE 4*NCELL+RL*GW
%define INI_MAX 14000               ; GEOS.INI read to O_SHOWN at startup
; cell value: bits 0-2 colour 1..6 (7 = white flash), bit 3 dark grain,
; bit 5 = will be cleared, bit 6 = seen by the flood fill
%define C_MARK  0x20
%define C_SEEN  0x40

; ---- layout ----
%define MARG 8                      ; margin of the window
%define FR   3                      ; wooden frame of the board
%define PW   200                    ; panel width
%define SGAP 6                      ; gap between the tray slots
%define SLOT_Y 100                  ; slots start below the panel top
%define HINT_H 62                   ; hint lines below the slots

; ---- colour numbers of coltab (see set_ucolor) ----
%define K_BOARD 0                   ; 1..6 sand, 7 white, 9..14 dark sand
%define K_WOOD  16
%define K_FRAME 17
%define K_LINE  18
%define K_SLOT  19
%define K_SEL   20
%define K_WHITE 21
%define T_WHITE  15                 ; text colours (GEOS palette)
%define T_YELLOW 14

; Process data, same layout as the SDK application template / Sarkwo.
%define V_WIN     0xAE
%define V_ODS     0xC0
%define V_OSI     0xC2
%define VIS_CLASS 0x100
%define V_FW   0xC4
%define V_FH   0xC6
%define V_WTAB 0xC8
%define V_INFO 0xCA
%define UI_RES   3
%define D_DLG    0xac          ; GenSummons "Info ueber Sandfall" (postbuild.pl)
%define C_DLG    7
%define VIS_RES   11
%define VIS_CHUNK 0x22
%define MRF_PROCESSED 0x8000

; VIS_ENTER/FILL wie in Sarkwo/Net: Objektadresse sichern, DS auf die
; Prozessdaten; FILL ist fill_rect mit vier Konstanten.
%macro VIS_ENTER 0
 mov [es:V_ODS],ds
 mov [es:V_OSI],si
 push es
 pop ds
%endmacro

%macro FILL 4
 mov ax,%1
 mov bx,%2
 mov cx,%3
 mov dx,%4
 call fill_rect
%endmacro

G1_METHOD 0x0a01, app_open
G1_METHOD 0x0a03, app_close
G1_METHOD 0x0004, meta_attach
G1_METHOD 0x0057, view_closed
G1_METHOD 0x0049, info_exposed
G1_METHOD 0x007b, info_kbd
G1_METHOD 0x0c03, info_menu
G1_METHOD 0x0c04, info_ok
; Messages of our Vis object: draw, exposed, keys, mouse button down / up,
; drag, pointer, "Neues Spiel" (menu, 0C20h)
; Methodentabelle des Vis-Objekts: Nachrichtennummern und Handler in gleicher
; Reihenfolge, darunter Maus runter (00C3h), hoch (00C4h), Ziehen (00CBh),
; Zeiger (007Ah) und Neues Spiel (0C20h); die Nummern muessen zur Oberflaeche
; in postbuild.pl passen.
vis_class_table:
 db 'G1VISCLS'
 dw 8
 dw 0x2071,0x0049,0x007b,0x00c3,0x00c4,0x00cb,0x007a,0x0c20
 dw vis_draw,vis_exposed,vis_kbd_char,vis_start_select
 dw vis_end_select,vis_drag_select,vis_ptr,m_newgame

app_open:
 push es
 pop ds
 mov word [V_WIN],0
 mov di,PROCESS_CLASS
 KCALL 489
 retf

app_close:
 xor cx,cx
 retf

meta_attach:
 mov di,PROCESS_CLASS
 KCALL 489
 retf

view_closed:
 cmp word [V_INFO],0
 je .main
 mov word [V_INFO],0
 jmp .super
.main:
 mov word [V_WIN],0
.super:
 mov di,PROCESS_CLASS
 KCALL 489
 retf

; ---------------------------------------------------------------- info dialog
; Taken over unchanged from Sarkwo 1.2 (GeoArrows 1.2, BeispielApp 2.4).
; Info-Dialog (aus Sarkwo uebernommen): V_INFO setzen, GenSummons oeffnen, ESC
; schliesst ihn (info_kbd), andere Tasten weiter.
; info_exposed/info_bounds/info_paint malen die info_tab-Zeilen (Groesse, Y,
; Text; 1 = Logo, 0 = Ende) zentriert mit den Berkeley-Breiten aus
; berkwidth.inc; info_font merkt die Tabelle.
info_menu:
 mov word [V_INFO],1
 mov ax,0x4197                    ; MSG_GEN_INTERACTION_INITIATE
 mov si,D_DLG
 call info_ui_call
 retf

info_ok:
 retf

info_kbd:
 test dl,0x81
 jnz .pass
 cmp cl,0x1b                      ; ESC
 jne .pass
 cmp word [V_INFO],1
 jne .pass
 mov ax,0x419a                    ; MSG_GEN_INTERACTION_DISMISS
 mov si,D_DLG
 call info_ui_call
 retf
.pass:
 mov di,PROCESS_CLASS
 KCALL 489
 retf

info_ui_call:
 push bx
 push di
 push ax
 mov bx,UI_RES
 KCALL 150                        ; GeodeGetResourceHandle
 pop ax
 mov di,0x80c0
 KCALL 169                        ; ObjMessage (call)
 pop di
 pop bx
 ret

info_exposed:
 mov di,cx
 KCALL 211                        ; GrCreateState
 KCALL 446                        ; GrBeginUpdate
 call info_bounds
 call info_paint
 KCALL 447                        ; GrEndUpdate
 KCALL 212                        ; GrDestroyState
 retf

info_bounds:
 push di
 KCALL 440                        ; GrGetWinBounds
 pop di
 push ax
 push bx
 push cx
 push dx
 mov si,ax
 or si,bx
 jz .not
 mov dx,ax
 xor cx,cx
 xor ax,ax
 push di
 KCALL 310                        ; GrApplyTranslation
 pop di
.not:
 pop dx
 pop cx
 pop bx
 pop ax
 sub cx,ax
 sub dx,bx
 inc cx
 inc dx
 mov [V_FW],cx
 mov [V_FH],dx
 ret

info_paint:
 mov al,C_DLG
 push di
 xor ah,ah
 KCALL 355                        ; GrSetAreaColor
 pop di
 xor ax,ax
 xor bx,bx
 mov cx,[V_FW]
 mov dx,[V_FH]
 push di
 KCALL 336                        ; GrFillRect
 pop di
 mov al,0
 push di
 xor ah,ah
 KCALL 359                        ; GrSetTextColor
 pop di
 mov si,info_tab
.l:
 mov al,[cs:si]
 or al,al
 jz .d
 mov bx,[cs:si+1]
 add si,3
 cmp al,1
 je .logo
 xor ah,ah
 push si
 push bx
 call info_font
 pop bx
 pop si
 call info_center
.skip:
 mov al,[cs:si]
 inc si
 or al,al
 jnz .skip
 jmp .l
.logo:
 push si
 mov ax,[V_FW]
 sub ax,72
 sar ax,1
 push di
 push ds
 push cs
 pop ds
 mov si,logo_bmp
 xor dx,dx
 xor cx,cx
 KCALL 326                        ; GrDrawBitmap
 pop ds
 pop di
 pop si
 jmp .l
.d:
 ret

info_font:
 push di
 mov bx,bw10
 cmp ax,12
 jb .t
 mov bx,bw12
.t:
 mov [V_WTAB],bx
 mov dx,ax
 mov cx,FONT_BERK
 xor ah,ah
 KCALL 366                        ; GrSetFont
 pop di
 push di
 xor al,al
 mov ah,0xff
 KCALL 362                        ; GrSetTextStyle
 pop di
 ret

info_center:
 push bx
 xor dx,dx
 push si
.w:
 mov al,[cs:si]
 or al,al
 jz .e
 inc si
 sub al,0x20
 jb .w
 xor ah,ah
 mov bx,ax
 add bx,[V_WTAB]
 mov al,[cs:bx]
 add dx,ax
 jmp .w
.e:
 pop si
 pop bx
 mov ax,[V_FW]
 sub ax,dx
 sar ax,1
 jns .x
 xor ax,ax
.x:
 push di
 push si
 push ds
 push cs
 pop ds
 xor cx,cx
 KCALL 330                        ; GrDrawText
 pop ds
 pop si
 pop di
 ret

; size, y, text (GEOS charset: 0x9A o-umlaut, 0x9F u-umlaut, 0xA9 copyright,
; 0x8A a-umlaut, 0xA7 sz)
info_tab:
 db 12
 dw 6
 db 'Sandfall',0
 db 12
 dw 24
 db 'Version 1.0',0
 db 1
 dw 46
%ifdef LANG_EN
 db 10
 dw 126
 db 'Drop pieces of sand onto the hills;',0
 db 10
 dw 140
 db 'one colour from wall to wall vanishes',0
 db 10
 dw 154
 db 'After the iPhone sand block games',0
 db 10
 dw 168
 db 'in 8086 assembler for GeoWorks 1.*',0
%else
 db 10
 dw 126
 db 'Sandformen auf die H',0x9A,'gel fallen lassen;',0
 db 10
 dw 140
 db 'eine Farbe von Wand zu Wand verschwindet',0
 db 10
 dw 154
 db 'Nach den Sand-Block-Spielen am iPhone',0
 db 10
 dw 168
 db 'in 8086-Assembler f',0x9F,'r GeoWorks 1.*',0
%endif
 db 12
 dw 190
 db '2026 ',0xA9,' by M',0x9A,'llerjaner',0
 db 12
 dw 208
 db 'Johannes M',0x9A,'ller, Syhra',0
%ifdef LANG_EN
 db 10
 dw 228
 db 'Apache License 2.0',0
%else
 db 10
 dw 228
 db 'Apache-Lizenz 2.0',0
%endif
 db 10
 dw 242
 db 'Build: 20261215-SNDF1',0
 db 0

; ---------------------------------------------------------------- vis
; Zeichnen: V_WIN=1 erlaubt spaeteres Malen ausserhalb. Beim ersten Mal
; init_game (Speicher, Echtfarben-Erkennung, Rekord, neues Spiel); schlaegt
; die Speicheranforderung fehl, bleibt inited=0 und es wird nur eine
; Holzflaeche gemalt statt abzustuerzen. Sonst Fenster vermessen, Layout
; rechnen, alles malen. Das Layout wird bei jedem Zeichnen neu gerechnet,
; damit Vergroessern und Maximieren das Feld mitwachsen lassen.
vis_draw:
 VIS_ENTER
 mov word [V_WIN],1
 mov di,bp
 cmp byte [cs:inited],0
 jne .paint
 push di
 call init_game
 pop di
 cmp byte [cs:inited],0
 je .nomem                       ; no memory for the grains
.paint:
 call win_bounds
 call layout
 call paint_all
 jmp vis_ret
.nomem:
 mov byte [cs:tc],0
 mov al,K_WOOD
 call set_ucolor
 xor ax,ax
 xor bx,bx
 mov cx,4000
 mov dx,3000
 call fill_rect
 jmp vis_ret

vis_exposed:
 VIS_ENTER
 mov word [V_WIN],1
 mov ax,0x0049
 jmp vis_super

vis_ret:
 mov si,[V_OSI]
 mov ds,[V_ODS]
 retf

; pass the message in AX on to VisContentClass (CX, DX, BP unchanged)
vis_super:
 push ds
 pop es
 mov si,[V_OSI]
 mov ds,[V_ODS]
 mov di,VIS_CLASS
 KCALL 489
 retf

; menu "Neues Spiel" (0C20h, sent to this object)
m_newgame:
 VIS_ENTER
 cmp byte [cs:inited],0
 je .r
 call new_game
 call redraw_all
.r:
 jmp vis_ret

vis_kbd_char:
 VIS_ENTER
 test dl,0x81                    ; ignore key releases (see Snake)
 jnz .pass
 cmp byte [cs:inited],0
 je .pass
 cmp ch,0xff
 jne .ascii
 cmp cl,0x91                     ; VC_DOWN
 je .drop
 cmp cl,0x92                     ; VC_RIGHT
 je .right
 cmp cl,0x93                     ; VC_LEFT
 je .left
 cmp cl,0x90                     ; VC_UP: next piece of the tray
 je .cycle
 cmp cl,0x8d                     ; VC_ENTER
 je .drop
 jmp .pass
.ascii:
 mov al,cl
 cmp al,' '
 je .drop
 cmp al,13
 je .drop
 cmp al,'1'
 jb .letters
 cmp al,'3'
 ja .letters
 sub al,'1'
 call choose_slot
 jmp .eaten
.letters:
 or al,0x20
 cmp al,'n'
 je .new
 jmp .pass
.left:
 mov ax,-3
 jmp .move
.right:
 mov ax,3
.move:
 cmp byte [cs:over],0
 jne .eaten
 cmp byte [cs:sel],0xff
 jne .moveit
 push ax
 call first_free
 call choose_slot
 pop ax
.moveit:
 add ax,[cs:pcol]
 call set_pcol
 call show_piece
 jmp .eaten
.cycle:
 call next_slot
 jmp .eaten
.drop:
 cmp byte [cs:over],0
 jne .new
 call drop
 jmp .eaten
.new:
 call new_game
 call redraw_all
.eaten:
 mov ax,MRF_PROCESSED
 jmp vis_ret
.pass:
 mov ax,0x007b
 jmp vis_super

; MSG_META_START_SELECT: CX,DX = position. A click on a piece of the tray
; picks it, a click on the board takes the picked piece there; both hold
; the mouse until the button is released (vis_end_select drops the piece
; when the mouse is over the board then).
; Maus runter: Koordinaten auf Fensterursprung beziehen (ox/oy). Nach
; Spielende startet jeder Klick neu. Klick auf eine Ablage waehlt die Form,
; Klick aufs Feld nimmt die gewaehlte Form dorthin; in beiden Faellen wird die
; Maus festgehalten (grab_mouse), damit vis_ptr auch ausserhalb des Fensters
; das Ziehen weiterverfolgt.
vis_start_select:
 VIS_ENTER
 cmp byte [cs:inited],0
 je .done
 sub cx,[cs:ox]
 sub dx,[cs:oy]
 cmp byte [cs:over],0
 je .play
 call new_game
 call redraw_all
 jmp .done
.play:
 push cx
 push dx
 call slot_at                    ; AL = slot or FFh
 pop dx
 pop cx
 cmp al,0xff
 je .board
 call choose_slot
 cmp byte [cs:sel],0xff
 je .done
 mov byte [cs:dragging],1
 call grab_mouse
 jmp .done
.board:
 cmp byte [cs:sel],0xff
 je .done
 call over_board
 jc .done
 mov byte [cs:dragging],1
 call grab_mouse
 mov ax,cx
 call pcol_from_x
 call show_piece
.done:
 mov ax,MRF_PROCESSED
 jmp vis_ret

; MSG_META_END_SELECT: button released
vis_end_select:
 VIS_ENTER
 cmp byte [cs:dragging],0
 je .done
 sub cx,[cs:ox]
 sub dx,[cs:oy]
 call finish_drag
.done:
 mov ax,MRF_PROCESSED
 jmp vis_ret

; MSG_META_DRAG_SELECT: moving with the button held, the pointer does it
vis_drag_select:
 VIS_ENTER
 mov ax,MRF_PROCESSED
 jmp vis_ret

; 7Ah = MSG_META_PTR: while dragging the piece follows the mouse
vis_ptr:
 VIS_ENTER
 cmp byte [cs:dragging],0
 jne .drag
 mov ax,0x007a
 jmp vis_super
.drag:
 sub cx,[cs:ox]
 sub dx,[cs:oy]
 test bp,0x803c                  ; button still held? (as GeoMaler)
 jnz .down
 call finish_drag                ; released without END_SELECT
 jmp .done
.down:
 call left_of_tray
 jc .done
 mov ax,cx
 call pcol_from_x
 call show_piece
.done:
 mov ax,MRF_PROCESSED
 jmp vis_ret

; CX,DX = window position at the release: drop when the mouse is left of
; the tray (over the board or beside it); back over the tray = cancel
finish_drag:
 mov byte [cs:dragging],0
 call release_mouse
 call left_of_tray
 jc .r
 mov ax,cx
 call pcol_from_x
 jmp drop
.r:
 ret

; CX = x, DX = y: CF = 0 when the point lies over the board (or the
; strip of wood around it)
over_board:
 mov ax,[cs:bx0]
 sub ax,FR
 cmp cx,ax
 jl .no
 add ax,[cs:boardw]
 add ax,2*FR
 cmp cx,ax
 jge .no
 or dx,dx
 jl .no
 mov ax,[cs:by0]
 add ax,[cs:boardh]
 add ax,FR
 cmp dx,ax
 jge .no
 clc
 ret
.no:
 stc
 ret

; CX = x: CF = 0 when it lies left of the tray (half the margin before it)
left_of_tray:
 mov ax,[cs:px]
 sub ax,MARG/2
 cmp cx,ax
 jge .no
 clc
 ret
.no:
 stc
 ret

; CX = x, DX = y -> AL = tray slot under it or FFh
slot_at:
 mov al,0xff
 mov bx,[cs:px]
 cmp cx,bx
 jl .r
 add bx,[cs:ssz]
 cmp cx,bx
 jge .r
 mov bx,[cs:sy0]
 xor ah,ah
.l:
 cmp dx,bx
 jl .no
 mov si,bx
 add si,[cs:ssz]
 cmp dx,si
 jl .hit
 add bx,[cs:ssz]
 add bx,SGAP
 inc ah
 cmp ah,3
 jb .l
.no:
 mov al,0xff
 ret
.hit:
 mov al,ah
.r:
 ret

; UI export 213 / 204 on our object (as GeoMaler and KIDSDRAW): take and
; give back the mouse
grab_mouse:
 cmp byte [cs:grabbed],0
 jne .r
 mov byte [cs:grabbed],1
 push ds
 push si
 mov si,[V_OSI]
 mov ds,[V_ODS]
 LC 0,213
 pop si
 pop ds
.r:
 ret

release_mouse:
 cmp byte [cs:grabbed],0
 je .r
 mov byte [cs:grabbed],0
 push ds
 push si
 mov si,[V_OSI]
 mov ds,[V_ODS]
 LC 0,204
 pop si
 pop ds
.r:
 ret

; ---------------------------------------------------------------- tray
; AL = slot: pick it (when it still holds a piece) and show it above the
; board; the panel shows the choice.
choose_slot:
 cmp byte [cs:over],0
 jne .r
 cmp al,3
 jae .r
 xor ah,ah
 mov bx,ax
 cmp byte [cs:tused+bx],0
 jne .r
 mov [cs:sel],al
 mov ax,[cs:pcol]
 call set_pcol                   ; keep it inside for the new width
 call build_ovl
 call frame
 call panel_now
.r:
 ret

; Up arrow: the next piece of the tray
next_slot:
 cmp byte [cs:over],0
 jne .r
 mov al,[cs:sel]
 mov cx,3
.l:
 inc al
 cmp al,3
 jb .t
 xor al,al
.t:
 xor ah,ah
 mov bx,ax
 cmp byte [cs:tused+bx],0
 je choose_slot
 loop .l
.r:
 ret

; AL = first slot that still holds a piece (FFh none)
first_free:
 xor bx,bx
.l:
 cmp byte [cs:tused+bx],0
 je .f
 inc bx
 cmp bx,3
 jb .l
 mov al,0xff
 ret
.f:
 mov al,bl
 ret

; A new tray: three pieces with random shape and colour.
new_tray:
 call calc_stufe
 xor si,si
.l:
 mov bl,NSHAPE
 call rand_mod
 mov [cs:tshape+si],al
 mov bl,[cs:ncol]
 call rand_mod
 inc al
 mov [cs:tcolor+si],al
 mov byte [cs:tused+si],0
 inc si
 cmp si,3
 jb .l
 ret

; BX = address of the picked piece's shape record (SI = slot)
sel_shape:
 mov bl,[cs:sel]
 xor bh,bh
 mov si,bx
 mov bl,[cs:tshape+si]
 mov cl,4
 shl bx,cl
 add bx,shapes
 ret

; AX = wanted left grain column of the picked piece -> pcol (kept inside)
set_pcol:
 or ax,ax
 jge .p
 xor ax,ax
.p:
 cmp byte [cs:sel],0xff
 je .s
 push ax
 call sel_shape
 mov al,[cs:bx+1]                ; width in blocks
 mov cl,BS
 mul cl
 mov dx,GW
 sub dx,ax                       ; DX = rightmost column
 pop ax
 cmp ax,dx
 jle .s
 mov ax,dx
.s:
 mov [cs:pcol],ax
 ret

; AX = mouse x: the picked piece centred under the mouse
pcol_from_x:
 cmp byte [cs:sel],0xff
 je .r
 sub ax,[cs:bx0]
 jge .in
 xor ax,ax
.in:
 xor dx,dx
 div word [cs:g]                 ; AX = grain column under the mouse
 push ax
 call sel_shape
 mov al,[cs:bx+1]
 mov cl,BS
 mul cl
 shr ax,1
 mov dx,ax
 pop ax
 sub ax,dx
 call set_pcol
.r:
 ret

; Show the picked piece at its new place above the board.
show_piece:
 mov ax,[cs:pcol]
 cmp ax,[cs:lastpcol]
 je .r
 mov [cs:lastpcol],ax
 call build_ovl
 call frame
.r:
 ret

; ---------------------------------------------------------------- pieces
; The picked piece above the red line into the overlay (O_OVL); nothing
; when no piece is picked or the game is over.
; Vorschau ueber der roten Linie: Overlay loeschen und die Form dorthin
; stempeln; ohne Auswahl oder nach Spielende bleibt es leer. stamp_piece ist
; dieselbe Routine fuer Vorschau (O_OVL) und Fallenlassen (O_GRID),
; unterschieden nur durch stbase: Jeder Block wird BS x BS Koerner, die
; Unterkante der Form liegt auf Zeile RL-1, dunkle Koerner kommen aus der
; speckle-Tabelle (Index aus Kornposition und Blocknummer, damit nicht jeder
; Block gleich aussieht). ES zeigt dabei auf den Koernerblock.
build_ovl:
 mov es,[cs:gseg]
 mov di,O_OVL
 mov cx,RL*GW/2
 xor ax,ax
 cld
 rep stosw
 mov ax,[cs:pcol]
 mov [cs:lastpcol],ax
 cmp byte [cs:sel],0xff
 je .r
 cmp byte [cs:over],0
 jne .r
 mov word [cs:stbase],O_OVL
 jmp stamp_piece
.r:
 ret

; The picked piece as grains into the array at stbase (O_OVL or O_GRID),
; left column pcol, bottom row RL-1. Dark grains after the speckle table.
stamp_piece:
 call sel_shape
 mov [cs:stshape],bx
 mov al,[cs:tcolor+si]
 mov [cs:stcol],al
 mov al,[cs:bx+2]                ; height in blocks
 mov cl,BS
 mul cl
 mov dx,RL
 sub dx,ax
 mov [cs:sttop],dx               ; top row of the piece
 mov es,[cs:gseg]
 mov byte [cs:stblk],0
.block:
 mov bx,[cs:stshape]
 mov al,[cs:stblk]
 cmp al,[cs:bx]
 jae .r
 xor ah,ah
 shl ax,1
 add bx,ax
 mov al,[cs:bx+3]                ; block column
 mov cl,BS
 mul cl
 add ax,[cs:pcol]
 mov [cs:stx],ax
 mov al,[cs:bx+4]                ; block row
 mov cl,BS
 mul cl
 add ax,[cs:sttop]
 mov [cs:sty],ax
 xor dx,dx                       ; DL = grain row, DH = grain column
.grain:
 mov al,dl
 add al,[cs:sty]
 mov ah,GW
 mul ah
 add ax,[cs:stx]
 mov bl,dh
 xor bh,bh
 add ax,bx
 add ax,[cs:stbase]
 mov di,ax
 ; speckle: entry (row*BS + column + 7*block) mod 36
 mov al,dl
 mov ah,BS
 mul ah
 add al,dh
 mov ah,[cs:stblk]
 mov bl,ah
 shl ah,1
 shl ah,1
 shl ah,1
 sub ah,bl
 add al,ah
 xor ah,ah
 mov bl,BS*BS
 div bl
 mov bl,ah
 xor bh,bh
 mov al,[cs:stcol]
 cmp byte [cs:speckle+bx],0
 je .light
 or al,8
.light:
 mov [es:di],al
 inc dh
 cmp dh,BS
 jb .grain
 xor dh,dh
 inc dl
 cmp dl,BS
 jb .grain
 inc byte [cs:stblk]
 jmp .block
.r:
 ret

; ---------------------------------------------------------------- game
; Einmalige Einrichtung: Koernerblock anfordern (MemAlloc, CX= 0C000h heisst
; genullt und gesperrt, Annahme aus dem Kopf), Zufallskeim aus dem
; BIOS-Tickzaehler (ungerade gemacht, damit er nie 0 ist), Echtfarben aus
; GEOS.INI erkennen, Rekord laden und das erste Spiel aufbauen. Fehler beim
; Speicher: inited bleibt 0.
init_game:
 mov ax,BLKSIZE
 mov cx,0xc000
 KCALL 0                         ; MemAlloc zeroed + locked
 jc .r
 mov [cs:ghan],bx
 mov [cs:gseg],ax
 push es
 mov ax,0x40
 mov es,ax
 mov ax,[es:0x6c]                ; BIOS tick counter seeds the dice
 pop es
 or ax,1
 mov [cs:seed],ax
 call detect_tc
 call load_best
 mov byte [cs:inited],1
 call new_game
.r:
 ret

; Neues Spiel: Nur das Feld loeschen (O_GRID), Punkte und Gewinn auf 0,
; Spielende und Ziehen zurueck, neue Ablage wuerfeln, erste Form waehlen und
; mittig ueber dem Feld zeigen. Der Rekord und der gezeigte Stand O_SHOWN
; bleiben; paint_all gleicht ab.
new_game:
 mov es,[cs:gseg]
 xor di,di
 mov cx,NCELL/2
 xor ax,ax
 cld
 rep stosw
 mov word [cs:score],0
 mov word [cs:score+2],0
 mov word [cs:gain],0
 mov word [cs:gain+2],0
 mov byte [cs:over],0
 mov byte [cs:dragging],0
 call new_tray
 mov byte [cs:sel],0
 mov ax,(GW-BS*3)/2
 call set_pcol
 jmp build_ovl

; Space, release over the board: the picked piece falls as sand.
; Fallen lassen, der ganze Zug: Form ins Feld stempeln, Ablage als verbraucht
; markieren, Punkte fuer die Bloecke (6 je Block, Gestaltungswert), Vorschau
; loeschen und sofort malen, damit die Form sichtbar wird, bevor sie faellt.
; Dann settle, und in der Kette: find_clears meldet die Kornzahl der
; Wand-zu-Wand-Flaechen, Punkte sind Kornzahl mal Kettenstufe (chain waechst
; je Runde), flash_clears laesst sie verschwinden, settle laesst nachfallen.
; Bleibt danach Sand ueber der roten Linie (Zeilen 0..RL-1 nicht leer), ist
; das Spiel vorbei. Sonst Stufe/Rekord pflegen und die naechste freie Form
; waehlen; ist die Ablage leer, neu wuerfeln.
drop:
 cmp byte [cs:over],0
 jne .r
 cmp byte [cs:sel],0xff
 je .r
 mov word [cs:gain],0
 mov word [cs:gain+2],0
 mov word [cs:stbase],O_GRID
 call stamp_piece
 call sel_shape
 mov byte [cs:tused+si],1
 mov al,[cs:bx]                  ; blocks: 6 points each
 mov cl,6
 mul cl
 xor dx,dx
 call add_gain
 mov byte [cs:sel],0xff
 call build_ovl
 call frame
 call panel_now
 call settle
 mov word [cs:chain],1
.clear:
 call find_clears                ; AX = grains of patches from wall to wall
 or ax,ax
 jz .end
 mul word [cs:chain]
 call add_gain
 call flash_clears
 call panel_now
 call settle
 inc word [cs:chain]
 jmp .clear
.end:
 ; game over when sand stays above the red line
 mov es,[cs:gseg]
 xor di,di
 mov cx,RL*GW
 xor al,al
 cld
 repe scasb
 je .alive
 mov byte [cs:over],1
.alive:
 call calc_stufe
 call new_best
 cmp byte [cs:over],0
 jne .show
 call first_free
 cmp al,0xff
 jne .pick
 call new_tray
 xor al,al
.pick:
 mov [cs:sel],al
 mov ax,[cs:pcol]
 call set_pcol
 call build_ovl
 call frame
.show:
 call panel_now
.r:
 ret

; DX:AX points: to the score and to the gain shown in the panel
add_gain:
 add [cs:score],ax
 adc [cs:score+2],dx
 add [cs:gain],ax
 adc [cs:gain+2],dx
 ret

; a new record is written at once (STATE\SANDFALL.SCO)
new_best:
 mov ax,[cs:score]
 mov dx,[cs:score+2]
 cmp dx,[cs:best+2]
 jb .r
 ja .yes
 cmp ax,[cs:best]
 jbe .r
.yes:
 mov [cs:best],ax
 mov [cs:best+2],dx
 call save_best
.r:
 ret

; Stufe (level) from the score; it decides the number of colours.
calc_stufe:
 mov ax,[cs:score]
 mov dx,[cs:score+2]
 mov cx,1
 mov si,stufen
.l:
 mov bx,[cs:si+2]
 cmp bx,0xffff
 je .d
 cmp dx,bx
 ja .up
 jb .d
 cmp ax,[cs:si]
 jb .d
.up:
 inc cx
 add si,4
 jmp .l
.d:
 mov [cs:stufe],cx
 mov ax,cx
 add ax,3
 cmp ax,6
 jbe .n
 mov ax,6
.n:
 mov [cs:ncol],al
 ret

; Dice: 16-bit LCG, the high byte is used. BL = n -> AL = 0..n-1
rand_mod:
 mov ax,[cs:seed]
 mov cx,25173
 mul cx
 add ax,13849
 mov [cs:seed],ax
 mov al,ah
 xor ah,ah
 div bl
 mov al,ah
 ret

; ---------------------------------------------------------------- sand
; One step: every grain falls one row when the cell below is free,
; otherwise it slides to a free cell diagonally below (the side to try
; first alternates). Rows from the bottom up, so a grain moves once per
; step; the direction of each row alternates as well. moved = 1 if any.
; Ein Sandschritt: Zeilen von unten nach oben, damit ein Korn pro Schritt nur
; eine Zeile faellt und nicht durchrutscht. Die Laufrichtung jeder Zeile
; wechselt mit tick und Zeile, damit Haeufen nicht einseitig wachsen. Korn
; faellt gerade, wenn darunter frei ist; sonst diagonal, wobei die zuerst
; versuchte Seite mit Spalte und tick wechselt (try_left/try_right pruefen
; Rand und Zielzelle und melden Erfolg im CF). moved sagt settle, ob sich noch
; etwas bewegt hat.
sand_step:
 mov es,[cs:gseg]
 mov byte [cs:moved],0
 inc word [cs:tick]
 mov word [cs:sy],GH-2
.row:
 mov ax,[cs:sy]
 mov dx,GW
 mul dx
 mov si,ax                       ; SI = first cell of the row
 mov ax,[cs:sy]
 add ax,[cs:tick]
 test al,1
 jz .ltr
 add si,GW-1
 mov bx,GW-1                     ; BX = column
 mov word [cs:step],-1
 jmp .go
.ltr:
 xor bx,bx
 mov word [cs:step],1
.go:
 mov cx,GW
.cell:
 mov al,[es:si]
 or al,al
 jz .next
 cmp byte [es:si+GW],0
 jne .diag
 mov [es:si+GW],al
 mov byte [es:si],0
 mov byte [cs:moved],1
 jmp .next
.diag:
 mov dx,bx
 add dx,[cs:tick]
 test dl,1
 jz .rfirst
 call try_left
 jnc .next
 call try_right
 jmp .next
.rfirst:
 call try_right
 jnc .next
 call try_left
.next:
 add si,[cs:step]
 add bx,[cs:step]
 loop .cell
 dec word [cs:sy]
 jns .row
 ret

try_left:
 or bx,bx
 jz .no
 cmp byte [es:si+GW-1],0
 jne .no
 mov [es:si+GW-1],al
 mov byte [es:si],0
 mov byte [cs:moved],1
 clc
 ret
.no:
 stc
 ret

try_right:
 cmp bx,GW-1
 jae .no
 cmp byte [es:si+GW+1],0
 jne .no
 mov [es:si+GW+1],al
 mov byte [es:si],0
 mov byte [cs:moved],1
 clc
 ret
.no:
 stc
 ret

; Let the sand fall until it rests: two steps per frame.
; Fallen lassen bis zur Ruhe: Zwei Schritte je Bild und ein Tick Schlaf
; dazwischen (Erfahrungswerte fuer Tempo und Flackerfreiheit), MAXSTEP ist die
; Sicherheitsgrenze, falls je ein Korn ewig rutschen sollte. Am Ende ein
; letztes Bild mit dem Ruhezustand.
settle:
 mov word [cs:nstep],0
.l:
 call sand_step
 cmp byte [cs:moved],0
 je .done
 call sand_step
 call frame
 mov ax,1
 call sleep_ax
 add word [cs:nstep],2
 cmp word [cs:nstep],MAXSTEP
 jb .l
.done:
 jmp frame

; Patches of one colour (grains touching, also diagonally) that reach from
; the left wall to the right wall get C_MARK. AX = number of marked grains.
; Wand-zu-Wand-Flaechen suchen, Farbe fuer Farbe: Start ist jede Zelle der
; linken Wand mit dieser Farbe; von dort Flutfuellung ueber alle acht Nachbarn
; (auch diagonal zaehlt als verbunden), C_SEEN markiert Besuchte, die
; Warteschlange behaelt alle Zellen der Flaeche. Erreicht eine Zelle die
; rechte Wand (Spalte GW-1), bekommen alle Zellen der Warteschlange C_MARK und
; zaehlen mit. Wichtig: Nur Flaechen mit linker Wand koennen beide Waende
; verbinden, deshalb genuegt der Start an der linken Wand. Am Ende werden alle
; C_SEEN-Bits wieder geloescht, C_MARK bleibt fuer flash_clears stehen.
; Rueckgabe AX ist die Kornzahl.
find_clears:
 mov es,[cs:gseg]
 mov word [cs:fctotal],0
 mov byte [cs:fccol],1
.colour:
 mov word [cs:fcy],0
.start:
 mov ax,[cs:fcy]
 mov dx,GW
 mul dx
 mov si,ax                       ; left wall cell of this row
 mov al,[es:si]
 test al,C_SEEN
 jnz .nexty
 and al,7
 cmp al,[cs:fccol]
 jne .nexty
 ; flood fill from here; the queue keeps every cell of the patch
 or byte [es:si],C_SEEN
 mov [es:O_QUEUE],si
 mov word [cs:qhead],0
 mov word [cs:qtail],1
 mov byte [cs:fcright],0
.bfs:
 mov bx,[cs:qhead]
 cmp bx,[cs:qtail]
 jae .bfsdone
 inc word [cs:qhead]
 shl bx,1
 mov ax,[es:bx+O_QUEUE]
 mov [cs:fcp],ax
 mov dl,GW
 div dl                          ; AL = row, AH = column
 mov [cs:fcr],al
 mov [cs:fcc],ah
 cmp ah,GW-1
 jne .nb
 mov byte [cs:fcright],1
.nb:
 xor di,di                       ; DI = neighbour 0..7
.nbl:
 mov al,[cs:fcc]
 add al,[cs:nbdx+di]
 js .nbn
 cmp al,GW
 jae .nbn
 mov al,[cs:fcr]
 add al,[cs:nbdy+di]
 js .nbn
 cmp al,GH
 jae .nbn
 mov bx,di
 shl bx,1
 mov si,[cs:fcp]
 add si,[cs:nbofs+bx]
 mov al,[es:si]
 test al,C_SEEN
 jnz .nbn
 and al,7
 cmp al,[cs:fccol]
 jne .nbn
 or byte [es:si],C_SEEN
 mov bx,[cs:qtail]
 inc word [cs:qtail]
 shl bx,1
 mov [es:bx+O_QUEUE],si
.nbn:
 inc di
 cmp di,8
 jb .nbl
 jmp .bfs
.bfsdone:
 cmp byte [cs:fcright],0
 je .nexty
 mov cx,[cs:qtail]
 add [cs:fctotal],cx
 xor bx,bx
.mark:
 mov si,[es:bx+O_QUEUE]
 or byte [es:si],C_MARK
 add bx,2
 loop .mark
.nexty:
 inc word [cs:fcy]
 cmp word [cs:fcy],GH
 jb .start
 inc byte [cs:fccol]
 cmp byte [cs:fccol],7
 jb .colour
 ; forget the flood fill marks
 xor si,si
 mov cx,NCELL
.unsee:
 and byte [es:si],~C_SEEN & 0xff
 inc si
 loop .unsee
 mov ax,[cs:fctotal]
 ret

; The marked grains blink white three times and disappear.
flash_clears:
 mov cx,3
.l:
 push cx
 mov byte [cs:flash],1
 call frame
 mov ax,7
 call sleep_ax
 mov byte [cs:flash],0
 call frame
 mov ax,5
 call sleep_ax
 pop cx
 loop .l
 mov es,[cs:gseg]
 xor si,si
 mov cx,NCELL
.rm:
 test byte [es:si],C_MARK
 jz .k
 mov byte [es:si],0
.k:
 inc si
 loop .rm
 jmp frame

; ---------------------------------------------------------------- drawing
; GState for drawing outside MSG_VIS_DRAW (animation frames). DI = GState,
; CF = 1 when there is no window. gs_end releases it.
begin_direct:
 push si
 push bp
 mov bx,VIS_RES
 KCALL 150
 mov si,VIS_CHUNK
 mov ax,0x2063                   ; MSG_VIS_VUP_CREATE_GSTATE
 mov di,0x8080
 KCALL 169
 mov di,bp
 pop bp
 pop si
 or di,di
 jz .no
 clc
 ret
.no:
 stc
 ret

gs_begin:
 cmp word [V_WIN],0
 je .no
 cmp byte [cs:laid],0
 je .no
 mov ax,[V_ODS]
 mov [cs:sv_ods],ax
 mov ax,[V_OSI]
 mov [cs:sv_osi],ax
 call begin_direct
 jc .back
 mov [cs:gstate],di
 mov byte [cs:lastc],0xff
 call win_bounds
 clc
 ret
.back:
 call gs_restore
.no:
 stc
 ret

gs_end:
 mov di,[cs:gstate]
 KCALL 212                       ; GrDestroyState
gs_restore:
 mov ax,[cs:sv_ods]
 mov [V_ODS],ax
 mov ax,[cs:sv_osi]
 mov [V_OSI],ax
 ret

; one animation frame: the changed grains
frame:
 call gs_begin
 jc .r
 call render_diff
 call gs_end
.r:
 ret

panel_now:
 call gs_begin
 jc .r
 call paint_panel
 call gs_end
.r:
 ret

redraw_all:
 call gs_begin
 jc .r
 call paint_all
 call gs_end
.r:
 ret

sleep_ax:
 KCALL 184                       ; TimerSleep
 ret

; DI = gstate: window origin and size (origin -> 0,0), as GeoMaler
win_bounds:
 push di
 KCALL 440                       ; GrGetWinBounds
 pop di
 mov [cs:ox],ax
 mov [cs:oy],bx
 push ax
 push bx
 push cx
 push dx
 mov si,ax
 or si,bx
 jz .not
 mov dx,ax
 xor cx,cx
 xor ax,ax
 push di
 KCALL 310                       ; GrApplyTranslation
 pop di
.not:
 pop dx
 pop cx
 pop bx
 pop ax
 sub cx,ax
 sub dx,bx
 inc cx
 inc dx
 mov [cs:vw],cx
 mov [cs:vh],dx
 ret

; Grain size g from the window: the board as high as possible, the panel
; of PW pixels at the right. Board and panel are centred together.
; Layout aus der Fenstergroesse: Korngroesse g ist das Minimum aus dem, was
; Hoehe und Breite hergeben (Panel PW und Raender vorher abgezogen),
; mindestens 1. Die rote Linie bekommt lg = g/4+1 Pixel Hoehe extra, Zeilen
; darunter ruecken um lg nach unten (row_y). Feld und Panel werden zusammen
; zentriert, aber nie ueber den Mindestrand hinaus. Die Ablagefaecher teilen
; die Resthoehe durch drei, gedeckelt auf Panelbreite und mit Mindestgroesse;
; tg ist die Korngroesse in der Ablage. Alle Rand- und Abstandsmasse sind
; Gestaltungswerte. laid=1 erlaubt ab jetzt das Malen ausserhalb von
; MSG_VIS_DRAW.
layout:
 mov ax,[cs:vh]
 sub ax,2*MARG+2*FR+2
 jg .h1
 mov ax,1
.h1:
 xor dx,dx
 mov bx,GH
 div bx
 mov cx,ax                       ; CX = g by height
 mov ax,[cs:vw]
 sub ax,PW+3*MARG+2*FR
 jg .w1
 mov ax,1
.w1:
 xor dx,dx
 mov bx,GW
 div bx
 cmp ax,cx
 jbe .w2
 mov ax,cx
.w2:
 or ax,ax
 jnz .w3
 mov ax,1
.w3:
 mov [cs:g],ax
 shr ax,1
 shr ax,1
 inc ax
 mov [cs:lg],ax                  ; red line: g/4 + 1 pixels
 mov ax,[cs:g]
 mov bx,GW
 mul bx
 mov [cs:boardw],ax
 mov ax,[cs:g]
 mov bx,GH
 mul bx
 add ax,[cs:lg]
 mov [cs:boardh],ax
 ; x: board, frame, margin, panel centred in the window
 mov ax,[cs:vw]
 sub ax,[cs:boardw]
 sub ax,2*FR+MARG+PW
 sar ax,1
 cmp ax,MARG
 jge .x1
 mov ax,MARG
.x1:
 add ax,FR
 mov [cs:bx0],ax
 add ax,[cs:boardw]
 add ax,FR+MARG
 mov [cs:px],ax
 mov ax,[cs:vh]
 sub ax,[cs:boardh]
 sar ax,1
 cmp ax,MARG+FR
 jge .y1
 mov ax,MARG+FR
.y1:
 mov [cs:by0],ax
 sub ax,FR
 mov [cs:py],ax
 ; tray: three square slots under the score lines
 add ax,SLOT_Y
 mov [cs:sy0],ax
 mov ax,[cs:by0]
 add ax,[cs:boardh]
 add ax,FR
 sub ax,[cs:sy0]
 sub ax,HINT_H+2*SGAP
 jg .s1
 xor ax,ax
.s1:
 xor dx,dx
 mov bx,3
 div bx
 cmp ax,PW-10
 jbe .s2
 mov ax,PW-10
.s2:
 cmp ax,4*BS+6
 jae .s3
 mov ax,4*BS+6
.s3:
 mov [cs:ssz],ax
 sub ax,6
 xor dx,dx
 mov bx,4*BS
 div bx
 or ax,ax
 jnz .s4
 inc ax
.s4:
 mov [cs:tg],ax                  ; grain size of the tray pieces
 mov byte [cs:laid],1
 ret

; The whole view: wood, frame, board, red line, all grains, panel.
paint_all:
 mov byte [cs:lastc],0xff
 mov al,K_WOOD
 call set_ucolor
 xor ax,ax
 xor bx,bx
 mov cx,[cs:vw]
 mov dx,[cs:vh]
 call fill_rect
 mov al,K_FRAME
 call set_ucolor
 mov ax,[cs:bx0]
 sub ax,FR
 mov bx,[cs:by0]
 sub bx,FR
 mov cx,[cs:bx0]
 add cx,[cs:boardw]
 add cx,FR
 mov dx,[cs:by0]
 add dx,[cs:boardh]
 add dx,FR
 call fill_rect
 mov al,K_BOARD
 call set_ucolor
 mov ax,[cs:bx0]
 mov bx,[cs:by0]
 mov cx,ax
 add cx,[cs:boardw]
 mov dx,bx
 add dx,[cs:boardh]
 call fill_rect
 call paint_line
 ; the board is empty on the screen now
 push di
 mov es,[cs:gseg]
 mov di,O_SHOWN
 mov cx,NCELL/2
 xor ax,ax
 cld
 rep stosw
 pop di
 call render_diff
 jmp paint_panel

paint_line:
 mov al,K_LINE
 call set_ucolor
 mov ax,RL
 mul word [cs:g]
 add ax,[cs:by0]
 mov bx,ax
 mov dx,ax
 add dx,[cs:lg]
 mov ax,[cs:bx0]
 mov cx,ax
 add cx,[cs:boardw]
 jmp fill_rect

; Draw every cell whose shown value differs, in runs of equal value.
; Nur Aenderungen malen: Zeile fuer Zeile wird der anzuzeigende Wert
; (cell_disp) mit O_SHOWN verglichen; gleiche Werte in einer Zeile werden zu
; einem Lauf zusammengefasst und als ein Rechteck gemalt (draw_run), O_SHOWN
; wird dabei mitgefuehrt. Das ist der Grund, warum Fallen und Ziehen nicht
; flackern: Unveraenderte Koerner werden gar nicht erst angefasst. cell_disp
; nimmt leere Zellen ueber der Linie aus der Vorschau, blinkende aus C_MARK
; und maskiert sonst mit dmask (ohne Echtfarben faellt das Dunkel- Bit weg,
; damit die Palettenfarbe stimmt).
render_diff:
 mov es,[cs:gseg]
 xor si,si
 mov word [cs:ry],0
.row:
 mov word [cs:rx],0
.col:
 call cell_disp
 cmp al,[es:si+O_SHOWN]
 jne .run
 inc si
 inc word [cs:rx]
 cmp word [cs:rx],GW
 jb .col
 jmp .nextrow
.run:
 mov [cs:rv],al
 mov ax,[cs:rx]
 mov [cs:rx0],ax
.runl:
 mov al,[cs:rv]
 mov [es:si+O_SHOWN],al
 inc si
 inc word [cs:rx]
 cmp word [cs:rx],GW
 jae .draw
 call cell_disp
 cmp al,[cs:rv]
 je .runl
.draw:
 push si
 call draw_run
 pop si
 mov es,[cs:gseg]
 cmp word [cs:rx],GW
 jb .col
.nextrow:
 inc word [cs:ry]
 cmp word [cs:ry],GH
 jb .row
 ret

; SI = cell -> AL = value to show (ES = grain block)
cell_disp:
 mov al,[es:si]
 or al,al
 jnz .g
 cmp si,RL*GW
 jae .r
 mov al,[es:si+O_OVL]
.g:
 test al,C_MARK
 jz .m
 cmp byte [cs:flash],0
 je .m
 mov al,7
 ret
.m:
 and al,[cs:dmask]
.r:
 ret

; the run rx0..rx-1 of row ry in the colour rv
draw_run:
 mov al,[cs:rv]
 call set_ucolor
 mov ax,[cs:rx0]
 mul word [cs:g]
 add ax,[cs:bx0]
 push ax                         ; left
 mov ax,[cs:rx]
 mul word [cs:g]
 add ax,[cs:bx0]
 mov cx,ax                       ; right
 mov ax,[cs:ry]
 call row_y
 mov bx,ax                       ; top
 mov dx,ax
 add dx,[cs:g]                   ; bottom
 pop ax
 jmp fill_rect

; AX = row -> AX = its top y on the screen (rows below the red line lie
; lg pixels lower)
row_y:
 push dx
 cmp ax,RL
 pushf
 mul word [cs:g]
 add ax,[cs:by0]
 popf
 jb .r
 add ax,[cs:lg]
.r:
 pop dx
 ret

; AL = colour number (coltab): area colour as RGB with a true colour
; driver, else the GEOS palette index. Skipped when it is set already.
; Farbe setzen: coltab hat je Farbe sechs Byte (RGB, Palettenindex, Fuellung).
; Mit Echtfarben-Treiber geht RGB mit AH=80h an den Kern, sonst nur der
; Palettenindex. lastc merkt die zuletzt gesetzte Farbe; gleiches nochmal zu
; setzen wird uebersprungen, weil render_diff viele Laeufe derselben Farbe
; malt.
set_ucolor:
 cmp al,[cs:lastc]
 je .r
 mov [cs:lastc],al
 push bx
 push si
 xor ah,ah
 mov si,ax
 cmp byte [cs:tc],0
 je .pal
 shl si,1
 add si,ax
 shl si,1                        ; 6 bytes per colour
 mov al,[cs:coltab+si]
 mov bl,[cs:coltab+si+1]
 mov bh,[cs:coltab+si+2]
 mov ah,0x80
 jmp .set
.pal:
 shl si,1
 add si,ax
 shl si,1
 mov al,[cs:coltab+si+3]
 xor ah,ah
.set:
 push di
 push es
 push cx
 push dx
 KCALL 355                       ; GrSetAreaColor
 pop dx
 pop cx
 pop es
 pop di
 pop si
 pop bx
.r:
 ret

draw_text:
 push ds
 push es
 push cs
 pop ds
 push di
 KCALL 330                       ; GrDrawText
 pop di
 pop es
 pop ds
 ret

set_text_color:
 push di
 xor ah,ah
 KCALL 359                       ; GrSetTextColor
 pop di
 ret

set_font:
 push di
 KCALL 366                       ; GrSetFont
 pop di
 ret

; AX,BX = left, top; CX,DX = right, bottom (exclusive). GrFillRect of
; GeoWorks 1 fills up to and including its right and bottom coordinate
; (seen in GeoWorks 1.28: grains running over the red line ate one pixel
; of it on each side), so both are taken back by one pixel here.
fill_rect:
 push si
 push es
 push di
 dec cx
 dec dx
 KCALL 336                       ; GrFillRect
 pop di
 pop es
 pop si
 ret

ui_font:
 mov cx,FONT_UI
 mov dx,10
 mov ax,10
 jmp set_font

mid_font:
 mov cx,FONT_BERK
 mov dx,12
 mov ax,12
 jmp set_font

big_font:
 mov cx,FONT_TITLE
 mov dx,18
 mov ax,18
 jmp set_font

; ---- text buffer helpers
buf_reset:
 mov word [cs:blen],0
 ret

buf_str:
 jcxz .done
 mov al,[cs:si]
 mov bx,[cs:blen]
 mov [cs:buf+bx],al
 inc word [cs:blen]
 inc si
 dec cx
 jmp buf_str
.done:
 ret

; DX:AX as decimal number
buf_num32:
 xor cx,cx
.div:
 mov bx,10
 push ax
 mov ax,dx
 xor dx,dx
 div bx
 mov [cs:numhi],ax
 pop ax
 div bx
 push dx
 inc cx
 mov dx,[cs:numhi]
 mov bx,ax
 or bx,dx
 jnz .div
.out:
 pop ax
 add al,'0'
 mov bx,[cs:blen]
 mov [cs:buf+bx],al
 inc word [cs:blen]
 loop .out
 ret

buf_draw:
 mov si,buf
 mov cx,[cs:blen]
 jmp draw_text

; BX = y, SI/CX = label, DX:AX = number
num_line:
 push dx
 push ax
 push bx
 call buf_reset
 call buf_str
 pop bx
 pop ax
 pop dx
 push bx
 call buf_num32
 pop bx
 mov ax,[cs:px]
 jmp buf_draw

; The panel: title, score, record, level, status, tray, hints.
; Seitenleiste: Holzgrund nur rechts vom Feld, Titel, Punkte, Rekord, Stufe
; mit Farbenzahl, darunter entweder Spielende oder der letzte Gewinn, dann die
; drei Ablagefaecher und die Hinweise (nach Spielende die andere Liste).
; paint_slot malt ein Fach: gewaehlt hell mit weissem Rahmen, sonst dunkel;
; die Form darin zentriert in Ablage-Korngroesse tg, dunkle Koerner nur mit
; Echtfarben, weil die Palette sie nicht unterscheiden kann.
paint_panel:
 mov al,K_WOOD
 call set_ucolor
 mov ax,[cs:px]
 xor bx,bx
 mov cx,[cs:vw]
 mov dx,[cs:vh]
 call fill_rect
 mov al,T_YELLOW
 call set_text_color
 call big_font
 mov ax,[cs:px]
 mov bx,[cs:py]
 mov si,title
 mov cx,title_end-title
 call draw_text
 mov al,T_WHITE
 call set_text_color
 call mid_font
 mov ax,[cs:score]
 mov dx,[cs:score+2]
 mov bx,[cs:py]
 add bx,28
 mov si,s_score
 mov cx,s_score_end-s_score
 call num_line
 mov ax,[cs:best]
 mov dx,[cs:best+2]
 mov bx,[cs:py]
 add bx,46
 mov si,s_best
 mov cx,s_best_end-s_best
 call num_line
 ; "Stufe 2 - 5 Farben"
 call buf_reset
 mov si,s_stufe
 mov cx,s_stufe_end-s_stufe
 call buf_str
 mov ax,[cs:stufe]
 xor dx,dx
 call buf_num32
 mov si,s_dash
 mov cx,s_dash_end-s_dash
 call buf_str
 mov al,[cs:ncol]
 xor ah,ah
 xor dx,dx
 call buf_num32
 mov si,s_colours
 mov cx,s_colours_end-s_colours
 call buf_str
 mov ax,[cs:px]
 mov bx,[cs:py]
 add bx,64
 call buf_draw
 ; status
 mov bx,[cs:py]
 add bx,82
 cmp byte [cs:over],0
 je .gain
 mov al,T_YELLOW
 call set_text_color
 mov ax,[cs:px]
 mov si,s_over
 mov cx,s_over_end-s_over
 call draw_text
 jmp .tray
.gain:
 mov ax,[cs:gain]
 or ax,[cs:gain+2]
 jz .tray
 push bx
 call buf_reset
 mov si,s_gain
 mov cx,s_gain_end-s_gain
 call buf_str
 mov ax,[cs:gain]
 mov dx,[cs:gain+2]
 call buf_num32
 pop bx
 mov ax,[cs:px]
 call buf_draw
.tray:
 xor si,si
.slot:
 push si
 call paint_slot
 pop si
 inc si
 cmp si,3
 jb .slot
 ; hints below the tray
 mov al,T_WHITE
 call set_text_color
 call ui_font
 mov bx,[cs:ssz]
 add bx,SGAP
 mov ax,3
 mul bx
 add ax,[cs:sy0]
 add ax,2
 mov bx,ax
 mov si,hints
 cmp byte [cs:over],0
 je .hint
 mov si,hints_over
.hint:
 xor cx,cx
 mov cl,[cs:si]
 jcxz .hints_done
 inc si
 mov ax,[cs:px]
 push si
 push cx
 push bx
 call draw_text
 pop bx
 pop cx
 pop si
 add si,cx
 add bx,14
 jmp .hint
.hints_done:
 ret

; SI = slot: its square with the piece (when still there); the picked one
; is lighter with a white frame.
paint_slot:
 mov ax,[cs:ssz]
 add ax,SGAP
 mul si
 add ax,[cs:sy0]
 mov [cs:sly],ax
 mov al,[cs:sel]
 xor ah,ah
 cmp ax,si
 jne .notsel
 cmp byte [cs:over],0
 jne .notsel
 mov al,K_WHITE
 call set_ucolor
 mov ax,[cs:px]
 mov bx,[cs:sly]
 mov cx,ax
 add cx,[cs:ssz]
 mov dx,bx
 add dx,[cs:ssz]
 call fill_rect
 mov al,K_SEL
 call set_ucolor
 mov ax,[cs:px]
 add ax,2
 mov bx,[cs:sly]
 add bx,2
 mov cx,[cs:px]
 add cx,[cs:ssz]
 sub cx,2
 mov dx,[cs:sly]
 add dx,[cs:ssz]
 sub dx,2
 call fill_rect
 jmp .piece
.notsel:
 mov al,K_SLOT
 call set_ucolor
 mov ax,[cs:px]
 mov bx,[cs:sly]
 mov cx,ax
 add cx,[cs:ssz]
 mov dx,bx
 add dx,[cs:ssz]
 call fill_rect
.piece:
 cmp byte [cs:tused+si],0
 jne .r
 mov bl,[cs:tshape+si]
 xor bh,bh
 mov cl,4
 shl bx,cl
 add bx,shapes
 mov [cs:stshape],bx
 mov al,[cs:tcolor+si]
 mov [cs:stcol],al
 ; size in pixels: blocks * BS * tg, centred in the slot
 mov ax,BS
 mul word [cs:tg]
 mov [cs:tbpx],ax                ; one block
 mov al,[cs:bx+1]
 xor ah,ah
 mul word [cs:tbpx]
 mov dx,[cs:ssz]
 sub dx,ax
 sar dx,1
 add dx,[cs:px]
 mov [cs:tpx],dx
 mov bx,[cs:stshape]
 mov al,[cs:bx+2]
 xor ah,ah
 mul word [cs:tbpx]
 mov dx,[cs:ssz]
 sub dx,ax
 sar dx,1
 add dx,[cs:sly]
 mov [cs:tpy],dx
 mov byte [cs:stblk],0
.block:
 mov bx,[cs:stshape]
 mov al,[cs:stblk]
 cmp al,[cs:bx]
 jae .r
 xor ah,ah
 shl ax,1
 add bx,ax
 mov al,[cs:bx+3]
 xor ah,ah
 mul word [cs:tbpx]
 add ax,[cs:tpx]
 mov [cs:stx],ax
 mov bx,[cs:stshape]
 mov al,[cs:stblk]
 xor ah,ah
 shl ax,1
 add bx,ax
 mov al,[cs:bx+4]
 xor ah,ah
 mul word [cs:tbpx]
 add ax,[cs:tpy]
 mov [cs:sty],ax
 mov al,[cs:stcol]
 call set_ucolor
 mov ax,[cs:stx]
 mov bx,[cs:sty]
 mov cx,ax
 add cx,[cs:tbpx]
 mov dx,bx
 add dx,[cs:tbpx]
 call fill_rect
 ; dark grains as on the board (true colour only)
 cmp byte [cs:tc],0
 je .nextblk
 mov al,[cs:stcol]
 or al,8
 call set_ucolor
 xor dx,dx                       ; DL = grain row, DH = column
.grain:
 push dx
 mov al,dl
 mov ah,BS
 mul ah
 add al,dh
 mov ah,[cs:stblk]
 mov bl,ah
 shl ah,1
 shl ah,1
 shl ah,1
 sub ah,bl
 add al,ah
 xor ah,ah
 mov bl,BS*BS
 div bl
 mov bl,ah
 xor bh,bh
 pop dx
 cmp byte [cs:speckle+bx],0
 je .gn
 push dx
 mov al,dh
 xor ah,ah
 mul word [cs:tg]
 add ax,[cs:stx]
 mov cx,ax
 add cx,[cs:tg]
 pop dx
 push dx
 push ax
 mov al,dl
 xor ah,ah
 mul word [cs:tg]
 add ax,[cs:sty]
 mov bx,ax
 mov dx,ax
 add dx,[cs:tg]
 pop ax
 call fill_rect
 pop dx
.gn:
 inc dh
 cmp dh,BS
 jb .grain
 xor dh,dh
 inc dl
 cmp dl,BS
 jb .grain
.nextblk:
 inc byte [cs:stblk]
 jmp .block
.r:
 ret

; ---------------------------------------------------------------- colours
; true colour driver? GEOS.INI [screen 0] device line names 64K, 32K, ...
; (as GeoMaler; read into the grain block, which is still free)
; Echtfarben-Erkennung: GEOS.INI ins Hauptverzeichnis wechseln, Datei in den
; noch freien Koernerblock lesen (O_SHOWN-Bereich, INI_MAX Byte) und den
; Abschnitt [SCREEN 0] suchen; in dessen DEVICE-Zeile nach einem der
; Schluesselwoerter aus k_list sehen (64K, 32K, TRUECOLOR usw.). Treffer setzt
; tc=1 und dmask=0Fh, damit dunkle Koerner sichtbar bleiben; sonst
; Palettenbetrieb. line_has sucht ein Wort in einer Zeile,
; Gross-/Kleinschreibung egal; next_line springt zur naechsten Zeile. Das
; Verzeichnis wird per FilePushDir/FilePopDir gerettet und wiederhergestellt,
; auch bei jedem Fehlerausgang.
detect_tc:
 mov byte [cs:tc],0
 mov byte [cs:dmask],7
 KCALL 73                         ; FilePushDir
 mov ax,0
 KCALL 76                         ; FileSetStandardPath SP_TOP
 jc .pop
 push ds
 push cs
 pop ds
 mov dx,s_ini
 mov al,0x40
 KCALL 52                         ; FileOpen
 pop ds
 jc .pop
 mov bx,ax
 push bx
 push ds
 mov ds,[cs:gseg]
 mov dx,O_SHOWN
 mov cx,INI_MAX
 mov al,0
 KCALL 58                         ; FileRead
 jc .short
 mov cx,INI_MAX
.short:
 cmp cx,INI_MAX
 jbe .s1
 xor cx,cx
.s1:
 mov si,cx
 mov byte [si+O_SHOWN],0
 pop ds
 pop bx
 mov al,0
 KCALL 54                         ; FileClose
 push es
 mov es,[cs:gseg]
 mov di,O_SHOWN
.findsec:
 cmp byte [es:di],0
 je .no
 cmp byte [es:di],'['
 jne .nosec
 mov si,k_screen
 call line_has
 jnc .insec
.nosec:
 call next_line
 jmp .findsec
.insec:
 call next_line
 cmp byte [es:di],0
 je .no
 cmp byte [es:di],'['
 je .no
 cmp byte [es:di],';'
 je .insec
 mov si,k_device
 call line_has
 jc .insec
 mov si,k_list
.key:
 cmp byte [cs:si],0
 je .no
 call line_has
 jnc .yes
.skip:
 mov al,[cs:si]
 inc si
 or al,al
 jnz .skip
 jmp .key
.yes:
 mov byte [cs:tc],1
 mov byte [cs:dmask],0x0f
.no:
 pop es
.pop:
 KCALL 74                         ; FilePopDir
 ret

; does the line at ES:DI contain CS:SI (upper case)? CF clear = yes
line_has:
 push di
.outer:
 mov al,[es:di]
 or al,al
 jz .not
 cmp al,13
 je .not
 cmp al,10
 je .not
 push di
 push si
.inner:
 mov ah,[cs:si]
 or ah,ah
 jz .found
 mov al,[es:di]
 cmp al,'a'
 jb .cmp
 cmp al,'z'
 ja .cmp
 sub al,32
.cmp:
 cmp al,ah
 jne .miss
 inc si
 inc di
 jmp .inner
.miss:
 pop si
 pop di
 inc di
 jmp .outer
.found:
 pop si
 pop di
 pop di
 clc
 ret
.not:
 pop di
 stc
 ret

next_line:
 mov al,[es:di]
 or al,al
 jz .e
 inc di
 cmp al,10
 jne next_line
.e:
 ret

; ---------------------------------------------------------------- record
; STATE\SANDFALL.SCO: 'S','F', the record as a 32-bit number.
goto_state:
 mov ax,0
 KCALL 76
 mov bx,0
 mov dx,statedir
 KCALL 51                        ; FileSetCurrentPath
 ret

load_best:
 push ds
 push cs
 pop ds
 mov word [savebuf],0
 call goto_state
 mov al,0xc0
 mov dx,savename
 KCALL 52                        ; FileOpen
 jc .out
 push ax
 mov bx,ax
 mov al,0
 mov cx,6
 mov dx,savebuf
 KCALL 58                        ; FileRead
 pop bx
 mov ax,0
 KCALL 54                        ; FileClose
 cmp word [savebuf],'SF'
 jne .out
 mov ax,[savebuf+2]
 mov [best],ax
 mov ax,[savebuf+4]
 mov [best+2],ax
.out:
 pop ds
 ret

save_best:
 push ds
 push cs
 pop ds
 call goto_state
 mov word [savebuf],'SF'
 mov ax,[best]
 mov [savebuf+2],ax
 mov ax,[best+2]
 mov [savebuf+4],ax
 mov ah,1
 mov al,0xc1
 mov cx,0
 mov dx,savename
 KCALL 53                        ; FileCreate
 jc .out
 push ax
 mov bx,ax
 mov cx,6
 mov ax,0
 mov dx,savebuf
 KCALL 59                        ; FileWrite
 pop bx
 mov ax,0
 KCALL 54                        ; FileClose
.out:
 pop ds
 ret

; ---------------------------------------------------------------- data
%macro LINE 1+
 db %%e-%%s
%%s: db %1
%%e:
%endmacro

; Shapes: number of blocks, width, height, then column/row of each block
; (16 bytes each). After the pieces of the iPhone games.
shapes:
 db 3,1,3, 0,0, 0,1, 0,2,             0,0,0,0, 0,0,0     ; I3 standing
 db 3,3,1, 0,0, 1,0, 2,0,             0,0,0,0, 0,0,0     ; I3 lying
 db 4,4,1, 0,0, 1,0, 2,0, 3,0,        0,0,       0,0,0   ; I4 lying
 db 4,2,2, 0,0, 1,0, 0,1, 1,1,        0,0,       0,0,0   ; O
 db 4,3,2, 0,0, 1,0, 2,0, 1,1,        0,0,       0,0,0   ; T
 db 4,3,2, 1,0, 0,1, 1,1, 2,1,        0,0,       0,0,0   ; T upside down
 db 4,3,2, 1,0, 2,0, 0,1, 1,1,        0,0,       0,0,0   ; S
 db 4,3,2, 0,0, 1,0, 1,1, 2,1,        0,0,       0,0,0   ; Z
 db 4,2,3, 0,0, 0,1, 0,2, 1,2,        0,0,       0,0,0   ; L
 db 4,2,3, 1,0, 1,1, 1,2, 0,2,        0,0,       0,0,0   ; J
 db 3,2,2, 0,0, 0,1, 1,1,             0,0,0,0, 0,0,0     ; small L
 db 3,2,2, 1,0, 0,1, 1,1,             0,0,0,0, 0,0,0     ; small J
 db 5,3,3, 0,0, 0,1, 0,2, 1,2, 2,2,              0,0,0   ; big corner
 db 5,3,3, 0,0, 1,0, 2,0, 2,1, 2,2,              0,0,0   ; big corner 2
 db 2,1,2, 0,0, 0,1,                  0,0,0,0,0,0, 0,0,0 ; two standing
 db 2,2,1, 0,0, 1,0,                  0,0,0,0,0,0, 0,0,0 ; two lying

; dark grains inside a block (BS*BS), about one in six
speckle:
 db 0,0,1,0,0,0
 db 0,0,0,0,0,1
 db 1,0,0,0,0,0
 db 0,0,0,1,0,0
 db 0,1,0,0,0,0
 db 0,0,0,0,1,0

; the 8 neighbours for the flood fill
nbdx: db -1, 0, 1,-1, 1,-1, 0, 1
nbdy: db -1,-1,-1, 0, 0, 1, 1, 1
nbofs: dw -GW-1,-GW,-GW+1,-1,1,GW-1,GW,GW+1

; Stufe 2 from 10000 points, 3 from 30000, ... (32 bit, end FFFFh)
stufen:
 dd 10000, 30000, 60000, 100000, 150000
 dw 0,0xffff

; colours: red, green, blue (RGB for true colour), GEOS palette index, pad
coltab:
 db  32, 12,  6,  0, 0,0         ; 0 board
 db 214, 40, 36, 12, 0,0         ; 1 red
 db  72,186, 52, 10, 0,0         ; 2 green
 db  36, 84,226,  9, 0,0         ; 3 blue
 db 226,214, 24, 14, 0,0         ; 4 yellow
 db 244,142, 24,  6, 0,0         ; 5 orange
 db 164, 70,206, 13, 0,0         ; 6 purple
 db 255,255,255, 15, 0,0         ; 7 white (clearing)
 db  32, 12,  6,  0, 0,0         ; 8 (board)
 db 168, 26, 24,  4, 0,0         ; 9 dark red
 db  50,148, 36,  2, 0,0         ; 10 dark green
 db  24, 58,178,  1, 0,0         ; 11 dark blue
 db 186,174, 12, 14, 0,0         ; 12 dark yellow
 db 200,106, 12,  6, 0,0         ; 13 dark orange
 db 124, 46,164,  5, 0,0         ; 14 dark purple
 db 255,255,255, 15, 0,0         ; 15
 db 168,108, 58,  6, 0,0         ; 16 wood
 db  92, 52, 26,  8, 0,0         ; 17 frame
 db 236, 20, 20, 12, 0,0         ; 18 red line
 db 142, 88, 44,  8, 0,0         ; 19 slot
 db 206,152, 96,  7, 0,0         ; 20 picked slot
 db 255,255,255, 15, 0,0         ; 21 white

s_ini:    db 'GEOS.INI',0
k_screen: db '[SCREEN 0]',0
k_device: db 'DEVICE',0
k_list:   db '64K',0,'32K',0,'65536',0,'32768',0,'TRUECOLOR',0,'16M',0,'-BIT RGB',0,0
statedir: db 'STATE',0
savename: db 'SANDFALL.SCO',0

title: db 'Sandfall'
title_end:
s_dash: db ' - '
s_dash_end:
%ifdef LANG_EN
s_score: db 'Score: '
s_score_end:
s_best: db 'Best: '
s_best_end:
s_stufe: db 'Level '
s_stufe_end:
s_colours: db ' colours'
s_colours_end:
s_gain: db 'Last drop: +'
s_gain_end:
s_over: db 'Game over!'
s_over_end:
hints:
 LINE 'Click a piece or 1 2 3, drag it'
 LINE 'over the board (or arrow keys)'
 LINE 'and let go (or Space).'
 LINE 'One colour wall to wall vanishes.'
 db 0
hints_over:
 LINE 'Sand stayed above the red line.'
 LINE 'Click or Space: new game'
 db 0
%else
s_score: db 'Punkte: '
s_score_end:
s_best: db 'Rekord: '
s_best_end:
s_stufe: db 'Stufe '
s_stufe_end:
s_colours: db ' Farben'
s_colours_end:
s_gain: db 'Zuletzt: +'
s_gain_end:
s_over: db 'Spiel vorbei!'
s_over_end:
hints:
 LINE 'Form anklicken oder 1 2 3, aufs'
 LINE 'Feld ziehen (oder Pfeiltasten)'
 LINE 'und loslassen (oder Leertaste).'
 LINE 'Eine Farbe von Wand zu Wand weg!'
 db 0
hints_over:
 LINE 'Sand ',0x9F,'ber der roten Linie.'
 LINE 'Klick oder Leertaste: neues Spiel'
 db 0
%endif

; ---------------------------------------------------------------- variables
inited:   db 0
laid:     db 0
tc:       db 0
dmask:    db 7
lastc:    db 0xff
flash:    db 0
over:     db 0
sel:      db 0xff
dragging: db 0
grabbed:  db 0
moved:    db 0
ncol:     db 4
fccol:    db 0
fcright:  db 0
fcr:      db 0
fcc:      db 0
stblk:    db 0
stcol:    db 0
rv:       db 0
          db 0
gseg:     dw 0
ghan:     dw 0
seed:     dw 1
tick:     dw 0
step:     dw 0
sy:       dw 0
nstep:    dw 0
chain:    dw 0
stufe:    dw 1
pcol:     dw 0
lastpcol: dw 0
stbase:   dw 0
stshape:  dw 0
sttop:    dw 0
stx:      dw 0
sty:      dw 0
fctotal:  dw 0
fcy:      dw 0
fcp:      dw 0
qhead:    dw 0
qtail:    dw 0
rx:       dw 0
rx0:      dw 0
ry:       dw 0
ox:       dw 0
oy:       dw 0
vw:       dw 0
vh:       dw 0
g:        dw 1
lg:       dw 1
boardw:   dw 0
boardh:   dw 0
bx0:      dw 0
by0:      dw 0
px:       dw 0
py:       dw 0
sy0:      dw 0
ssz:      dw 0
tg:       dw 1
sly:      dw 0
tbpx:     dw 0
tpx:      dw 0
tpy:      dw 0
numhi:    dw 0
gstate:   dw 0
sv_ods:   dw 0
sv_osi:   dw 0
score:    dd 0
best:     dd 0
gain:     dd 0
tshape:   db 0,0,0
tcolor:   db 0,0,0
tused:    db 0,0,0
blen:     dw 0
buf:      times 48 db 0
savebuf:  times 6 db 0
%include "berkwidth.inc"
%include "logo.inc"
G1_FINISH
