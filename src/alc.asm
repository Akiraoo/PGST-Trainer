bits 64
; rsi = DrinkerStatus, ecx = new AlcoholCurrent (after lea)
    db 0x42,0x8D,0x0C,0x28          ; lea ecx,[rax+r13]
    push rdx
    push rax
    mov rdx,[rel playerDS]
    cmp rsi,rdx
    je .isme
    mov [rel otherDS],rsi
    mov al,[rel mode]
    cmp al,2
    je .clamp
    jmp .done
.isme:
    mov al,[rel mode]
    test al,al
    jz .done
.clamp:
    mov edx,[rsi+0x12C]
    dec edx
    cmp ecx,edx
    jle .done
    mov ecx,edx
.done:
    pop rax
    pop rdx
    db 0x41,0x8B,0xC6,0x85,0xC9,0x0F,0x4F,0xC1,0x8B,0x8E,0x2C,0x01,0x00,0x00
    jmp [rel retaddr]
align 8
retaddr:  dq 0
playerDS: dq 0
otherDS:  dq 0
mode:     dq 0
