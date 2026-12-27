#!/usr/bin/env python3
# Copyright (C) 2026 PRD LABS
# SPDX-License-Identifier: GPL-3.0-or-later
"""Tiny C64 test harness: 6502 core + KERNAL I/O traps + 1541-like file
semantics (errors 62 FILE NOT FOUND / 63 FILE EXISTS on channel 15)
+ optional REU (17xx DMA registers at $DF00)."""
import sys, random

class Disk:
    def __init__(self): self.files={}   # name -> [bytes, type]

class C64:
    def __init__(self, disk, reu_kb=0, inputs=(), echo=True, stop_after=None):
        self.m=bytearray(65536)
        self.disk=disk
        self.reu=bytearray(reu_kb*1024) if reu_kb else None
        self.reu_regs=[0]*16
        self.inputs=list(inputs); self.inbuf=[]
        self.echo=echo; self.screen=[]
        self.a=self.x=self.y=0; self.sp=0xFF; self.p=0x24; self.pc=0
        self.status=0; self.files={}; self.cin=0; self.cout=3
        self.la=self.fa=self.sa=0; self.fname=b''
        self.ds='00, OK,00,00'
        self.m[0xBA]=8; self.m[1]=0x37
        self.cycles=0
        self.max_sp_depth=0
        self.rng=random.Random(1)
        self.stop_after=stop_after
    # ---------- memory ----------
    def rd(self, a):
        if 0xDF00 <= a <= 0xDF0A:
            if self.reu is None: return self.rng.randrange(256)
            if a==0xDF00:
                v=self.reu_regs[0]; self.reu_regs[0]&=0x1F; return v|0x10
            return self.reu_regs[a-0xDF00]
        return self.m[a]
    def wr(self, a, v):
        if 0xDF00 <= a <= 0xDF0A:
            if self.reu is None: return
            self.reu_regs[a-0xDF00]=v
            if a==0xDF01 and (v & 0x80): self.dma(v)
            return
        self.m[a]=v
    def dma(self, cmd):
        r=self.reu_regs
        c64=r[2]|(r[3]<<8); ra=r[4]|(r[5]<<8)|(r[6]<<16); n=r[7]|(r[8]<<8)
        if n==0: n=0x10000
        size=len(self.reu)
        for i in range(n):
            ca=(c64+i)&0xFFFF; rr=(ra+i)%size
            if cmd & 3 == 0: self.reu[rr]=self.m[ca]
            elif cmd & 3 == 1: self.m[ca]=self.reu[rr]
            else: raise Exception('unsupported dma op')
        r[0] |= 0x40
    # ---------- stack ----------
    def push(self, v): self.m[0x100+self.sp]=v&0xFF; self.sp=(self.sp-1)&0xFF
    def pull(self): self.sp=(self.sp+1)&0xFF; return self.m[0x100+self.sp]
    # ---------- flags ----------
    def setnz(self, v): self.p=(self.p & 0x7D) | (v & 0x80) | (0 if v else 2)
    def C(self): return self.p & 1
    def setc(self, c): self.p=(self.p & 0xFE) | (1 if c else 0)
    # ---------- KERNAL ----------
    def out_char(self, c):
        if c==13: ch='\n'
        elif 32<=c<128: ch=chr(c)
        else: ch=''
        self.screen.append(ch)
        if self.echo: sys.stdout.write(ch)
    def kernal(self, addr):
        ok=lambda: self.setc(0)
        if addr==0xFFBA: self.la=self.a; self.fa=self.x; self.sa=self.y
        elif addr==0xFFBD:
            ptr=self.x|(self.y<<8); self.fname=bytes(self.m[ptr:ptr+self.a])
        elif addr==0xFFC0: self.k_open(); return
        elif addr==0xFFC3:
            f=self.files.pop(self.a,None)
            if f and f['mode']=='w' and f['ok']:
                self.disk.files[f['name']]=[bytes(f['data']), f['type']]
            ok()
        elif addr==0xFFC6:
            if self.x not in self.files: self.a=3; self.setc(1); return
            self.cin=self.x; ok()
        elif addr==0xFFC9:
            if self.x not in self.files: self.a=3; self.setc(1); return
            self.cout=self.x; ok()
        elif addr==0xFFCC: self.cin=0; self.cout=3
        elif addr==0xFFCF: self.a=self.k_chrin(); ok()
        elif addr==0xFFD2:
            if self.cout==3: self.out_char(self.a)
            else:
                f=self.files[self.cout]
                if f['mode']=='w': f['data'].append(self.a)
            ok()
        elif addr==0xFFB7: self.a=self.status; self.setnz(self.a)
        elif addr==0xFFE1:
            self.p |= 0x02 if False else 0; self.p &= ~0x02
        elif addr==0xFFE4:
            if not hasattr(self,'snap'): self.snap=bytes(self.m)
            self.a=13; self.setnz(13)
        elif addr==0xFFE7: self.files.clear(); self.cin=0; self.cout=3
        else: raise Exception('unhandled kernal %04X'%addr)
    def k_open(self):
        name=self.fname.decode('latin1')
        f={'dev':self.fa,'sa':self.sa,'mode':'r','data':b'','pos':0,'ok':True,'type':'PRG'}
        self.status=0
        if self.fa not in (8,):
            self.a=5; self.setc(1); return
        if self.sa==15:
            f['mode']='cmd'
        else:
            parts=name.split(',')
            base=parts[0]; opts=[p.strip().upper() for p in parts[1:]]
            if base.startswith('@'): raise Exception('program tried replace-save @:')
            mode='w' if 'W' in opts else 'r'
            typ='SEQ' if 'S' in opts else 'USR' if 'U' in opts else 'PRG'
            f['name']=base; f['mode']=mode; f['type']=typ
            if mode=='r':
                if base not in self.disk.files:
                    self.ds='62,FILE NOT FOUND,00,00'; f['ok']=False
                else:
                    f['data']=self.disk.files[base][0]; self.ds='00, OK,00,00'
            else:
                if base in self.disk.files:
                    self.ds='63,FILE EXISTS,00,00'; f['ok']=False
                else:
                    f['data']=bytearray(); self.ds='00, OK,00,00'
        self.files[self.la]=f; self.setc(0)
    def k_chrin(self):
        if self.cin==0:
            if not self.inbuf:
                if not self.inputs: raise Exception('program wants input but none left')
                line=self.inputs.pop(0)
                if self.echo: sys.stdout.write(line)
                self.screen.append(line)
                self.inbuf=list(line.encode('latin1'))+[13]
            return self.inbuf.pop(0)
        f=self.files[self.cin]
        if f['mode']=='cmd':
            s=(self.ds+'\r').encode()
            c=s[f['pos']] if f['pos']<len(s) else 13
            f['pos']+=1
            self.status = 0x40 if f['pos']>=len(s) else 0
            if f['pos']>=len(s): f['pos']=0; self.ds='00, OK,00,00'
            return c
        if not f['ok'] or f['mode']!='r':
            self.status=0x42; return 13
        d=f['data']
        if f['pos']>=len(d): self.status=0x42; return 13
        c=d[f['pos']]; f['pos']+=1
        self.status = 0x40 if f['pos']>=len(d) else 0
        return c
    # ---------- CPU ----------
    def run(self, start, max_cycles=2_000_000_000):
        self.pc=start; self.push(0xFF); self.push(0xFE)  # return to $FFFF -> stop
        m=self.m
        n=0
        while True:
            pc=self.pc
            if pc==0xFFFF: return n
            if pc>=0xFF00:
                self.kernal(pc)
                lo=self.pull(); hi=self.pull(); self.pc=((hi<<8)|lo)+1
                continue
            op=m[pc]
            n+=1
            if n>max_cycles: raise Exception('runaway')
            self.step(op, pc)
    def addr(self, mode, pc):
        m=self.m
        if mode=='imm': self.pc=pc+2; return pc+1
        if mode=='zp': self.pc=pc+2; return m[pc+1]
        if mode=='zpx': self.pc=pc+2; return (m[pc+1]+self.x)&0xFF
        if mode=='zpy': self.pc=pc+2; return (m[pc+1]+self.y)&0xFF
        if mode=='abs': self.pc=pc+3; return m[pc+1]|(m[pc+2]<<8)
        if mode=='absx': self.pc=pc+3; return ((m[pc+1]|(m[pc+2]<<8))+self.x)&0xFFFF
        if mode=='absy': self.pc=pc+3; return ((m[pc+1]|(m[pc+2]<<8))+self.y)&0xFFFF
        if mode=='indx':
            self.pc=pc+2; z=(m[pc+1]+self.x)&0xFF; return m[z]|(m[(z+1)&0xFF]<<8)
        if mode=='indy':
            self.pc=pc+2; z=m[pc+1]; return ((m[z]|(m[(z+1)&0xFF]<<8))+self.y)&0xFFFF
        if mode=='ind':
            self.pc=pc+3; a=m[pc+1]|(m[pc+2]<<8); return m[a]|(m[(a&0xFF00)|((a+1)&0xFF)]<<8)
        raise Exception(mode)
    def adc(self, v):
        if self.p & 8: raise Exception('decimal mode not emulated')
        r=self.a+v+self.C()
        self.p=(self.p & ~0x40) | (0x40 if (~(self.a^v) & (self.a^r) & 0x80) else 0)
        self.setc(r>0xFF); self.a=r&0xFF; self.setnz(self.a)
    def cmp(self, reg, v):
        r=(reg-v)&0x1FF; self.setc(reg>=v); self.setnz(r&0xFF)
    def step(self, op, pc):
        e=DECODE.get(op)
        if e is None: raise Exception('illegal opcode %02X at %04X'%(op,pc))
        mn,mode=e
        if mode in ('imp','acc'): self.pc=pc+1
        if mn=='LDA': self.a=self.rd(self.addr(mode,pc)); self.setnz(self.a)
        elif mn=='LDX': self.x=self.rd(self.addr(mode,pc)); self.setnz(self.x)
        elif mn=='LDY': self.y=self.rd(self.addr(mode,pc)); self.setnz(self.y)
        elif mn=='STA': self.wr(self.addr(mode,pc), self.a)
        elif mn=='STX': self.wr(self.addr(mode,pc), self.x)
        elif mn=='STY': self.wr(self.addr(mode,pc), self.y)
        elif mn in ('BNE','BEQ','BCC','BCS','BPL','BMI','BVC','BVS'):
            off=self.m[pc+1]; off = off-256 if off>127 else off
            self.pc=pc+2
            f={'BNE':not self.p&2,'BEQ':self.p&2,'BCC':not self.p&1,'BCS':self.p&1,
               'BPL':not self.p&0x80,'BMI':self.p&0x80,'BVC':not self.p&0x40,'BVS':self.p&0x40}[mn]
            if f: self.pc=(self.pc+off)&0xFFFF
        elif mn=='JSR':
            t=self.m[pc+1]|(self.m[pc+2]<<8); r=pc+2
            self.push(r>>8); self.push(r); self.pc=t
            self.max_sp_depth=max(self.max_sp_depth, 0xFF-self.sp)
        elif mn=='RTS':
            lo=self.pull(); hi=self.pull(); self.pc=((hi<<8)|lo)+1
        elif mn=='JMP': self.pc=self.addr(mode,pc)
        elif mn in ('CMP','CPX','CPY'):
            v=self.rd(self.addr(mode,pc)); self.cmp({'CMP':self.a,'CPX':self.x,'CPY':self.y}[mn], v)
        elif mn=='ADC': self.adc(self.rd(self.addr(mode,pc)))
        elif mn=='SBC': self.adc(self.rd(self.addr(mode,pc))^0xFF)
        elif mn=='AND': self.a&=self.rd(self.addr(mode,pc)); self.setnz(self.a)
        elif mn=='ORA': self.a|=self.rd(self.addr(mode,pc)); self.setnz(self.a)
        elif mn=='EOR': self.a^=self.rd(self.addr(mode,pc)); self.setnz(self.a)
        elif mn in ('INC','DEC'):
            a=self.addr(mode,pc); v=(self.rd(a)+(1 if mn=='INC' else -1))&0xFF; self.wr(a,v); self.setnz(v)
        elif mn=='INX': self.x=(self.x+1)&0xFF; self.setnz(self.x)
        elif mn=='INY': self.y=(self.y+1)&0xFF; self.setnz(self.y)
        elif mn=='DEX': self.x=(self.x-1)&0xFF; self.setnz(self.x)
        elif mn=='DEY': self.y=(self.y-1)&0xFF; self.setnz(self.y)
        elif mn in ('ASL','LSR','ROL','ROR'):
            if mode=='acc': v=self.a
            else: a=self.addr(mode,pc); v=self.rd(a)
            c=self.C()
            if mn=='ASL': self.setc(v&0x80); v=(v<<1)&0xFF
            elif mn=='LSR': self.setc(v&1); v>>=1
            elif mn=='ROL': self.setc(v&0x80); v=((v<<1)|c)&0xFF
            else: self.setc(v&1); v=(v>>1)|(c<<7)
            self.setnz(v)
            if mode=='acc': self.a=v
            else: self.wr(a,v)
        elif mn=='BIT':
            v=self.rd(self.addr(mode,pc))
            self.p=(self.p & 0x3D) | (v & 0xC0) | (0 if v & self.a else 2)
        elif mn=='TAX': self.x=self.a; self.setnz(self.x)
        elif mn=='TXA': self.a=self.x; self.setnz(self.a)
        elif mn=='TAY': self.y=self.a; self.setnz(self.y)
        elif mn=='TYA': self.a=self.y; self.setnz(self.a)
        elif mn=='TSX': self.x=self.sp; self.setnz(self.x)
        elif mn=='TXS': self.sp=self.x
        elif mn=='PHA': self.push(self.a)
        elif mn=='PLA': self.a=self.pull(); self.setnz(self.a)
        elif mn=='PHP': self.push(self.p|0x30)
        elif mn=='PLP': self.p=self.pull()
        elif mn=='CLC': self.setc(0)
        elif mn=='SEC': self.setc(1)
        elif mn=='CLI': self.p&=~4
        elif mn=='SEI': self.p|=4
        elif mn=='CLD': self.p&=~8
        elif mn=='SED': self.p|=8
        elif mn=='CLV': self.p&=~0x40
        elif mn=='NOP': pass
        elif mn=='BRK': raise Exception('BRK at %04X'%pc)
        else: raise Exception('not impl '+mn)

sys.path.insert(0, __import__('os').path.dirname(__file__))
from asm6502 import OPS
DECODE={}
for mn,modes in OPS.items():
    for mode,code in modes.items(): DECODE[code]=(mn,mode)

def load_prg(c, prg):
    addr=prg[0]|(prg[1]<<8)
    c.m[addr:addr+len(prg)-2]=prg[2:]
    return addr

def run_prg(prgpath, disk, inputs, reu_kb=0, echo=True, entry=None):
    c=C64(disk, reu_kb, inputs, echo)
    prg=open(prgpath,'rb').read()
    load_prg(c, prg)
    if entry is None:
        # parse "SYS nnnn" in basic stub
        txt=bytes(c.m[0x0801:0x0820])
        i=txt.index(0x9E); j=i+1; s=''
        while chr(txt[j]).isdigit() or txt[j]==32: s+=chr(txt[j]); j+=1
        entry=int(s)
    n=c.run(entry)
    return c, n
