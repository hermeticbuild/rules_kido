// BIOS loads the first sector at 0x7c00. Write a marker to isa-debugcon and
// signal completion through isa-debug-exit, without a guest OS or network.
.section .text
.code16
.globl _start
_start:
    cld
    xorw %ax, %ax
    movw %ax, %ds
    movw $(message - _start + 0x7c00), %si
    movw $0xe9, %dx
1:
    lodsb
    testb %al, %al
    jz 2f
    outb %al, %dx
    jmp 1b
2:
    movw $0xf4, %dx
    movb $0x21, %al
    outb %al, %dx
3:
    hlt
    jmp 3b

message:
    .asciz "X86_BOOT_OK\n"

.org 510
.short 0xaa55

// Pad the disk to one MiB for the BIOS's drive geometry.
.org 1048575
.byte 0
