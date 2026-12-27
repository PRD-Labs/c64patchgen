#!/usr/bin/env python3
# Copyright (C) 2026 PRD LABS
# SPDX-License-Identifier: GPL-3.0-or-later
"""Minimal two-pass 6502 assembler for an ACME-compatible subset.
Supports: * = addr, label = expr, labels (optional colon), !zone, .local labels,
!byte/!by, !word/!wo, !text/!tx (raw), !fill, !source, expressions with
+ - * / & | ^ << >> < > ( ) $hex %bin 'c' and *.
Usage: asm6502.py src.asm out.prg [listing.sym]
Build: python3 tools/asm6502.py src/patchgen.asm bin/patchgen.prg
"""
import re, sys, os

OPS = {
 'ADC': {'imm':0x69,'zp':0x65,'zpx':0x75,'abs':0x6D,'absx':0x7D,'absy':0x79,'indx':0x61,'indy':0x71},
 'AND': {'imm':0x29,'zp':0x25,'zpx':0x35,'abs':0x2D,'absx':0x3D,'absy':0x39,'indx':0x21,'indy':0x31},
 'ASL': {'acc':0x0A,'zp':0x06,'zpx':0x16,'abs':0x0E,'absx':0x1E},
 'BIT': {'zp':0x24,'abs':0x2C},
 'BPL': {'rel':0x10},'BMI': {'rel':0x30},'BVC': {'rel':0x50},'BVS': {'rel':0x70},
 'BCC': {'rel':0x90},'BCS': {'rel':0xB0},'BNE': {'rel':0xD0},'BEQ': {'rel':0xF0},
 'BRK': {'imp':0x00},
 'CMP': {'imm':0xC9,'zp':0xC5,'zpx':0xD5,'abs':0xCD,'absx':0xDD,'absy':0xD9,'indx':0xC1,'indy':0xD1},
 'CPX': {'imm':0xE0,'zp':0xE4,'abs':0xEC},
 'CPY': {'imm':0xC0,'zp':0xC4,'abs':0xCC},
 'DEC': {'zp':0xC6,'zpx':0xD6,'abs':0xCE,'absx':0xDE},
 'EOR': {'imm':0x49,'zp':0x45,'zpx':0x55,'abs':0x4D,'absx':0x5D,'absy':0x59,'indx':0x41,'indy':0x51},
 'CLC': {'imp':0x18},'SEC': {'imp':0x38},'CLI': {'imp':0x58},'SEI': {'imp':0x78},
 'CLV': {'imp':0xB8},'CLD': {'imp':0xD8},'SED': {'imp':0xF8},
 'INC': {'zp':0xE6,'zpx':0xF6,'abs':0xEE,'absx':0xFE},
 'JMP': {'abs':0x4C,'ind':0x6C},
 'JSR': {'abs':0x20},
 'LDA': {'imm':0xA9,'zp':0xA5,'zpx':0xB5,'abs':0xAD,'absx':0xBD,'absy':0xB9,'indx':0xA1,'indy':0xB1},
 'LDX': {'imm':0xA2,'zp':0xA6,'zpy':0xB6,'abs':0xAE,'absy':0xBE},
 'LDY': {'imm':0xA0,'zp':0xA4,'zpx':0xB4,'abs':0xAC,'absx':0xBC},
 'LSR': {'acc':0x4A,'zp':0x46,'zpx':0x56,'abs':0x4E,'absx':0x5E},
 'NOP': {'imp':0xEA},
 'ORA': {'imm':0x09,'zp':0x05,'zpx':0x15,'abs':0x0D,'absx':0x1D,'absy':0x19,'indx':0x01,'indy':0x11},
 'TAX': {'imp':0xAA},'TXA': {'imp':0x8A},'DEX': {'imp':0xCA},'INX': {'imp':0xE8},
 'TAY': {'imp':0xA8},'TYA': {'imp':0x98},'DEY': {'imp':0x88},'INY': {'imp':0xC8},
 'ROL': {'acc':0x2A,'zp':0x26,'zpx':0x36,'abs':0x2E,'absx':0x3E},
 'ROR': {'acc':0x6A,'zp':0x66,'zpx':0x76,'abs':0x6E,'absx':0x7E},
 'RTI': {'imp':0x40},'RTS': {'imp':0x60},
 'SBC': {'imm':0xE9,'zp':0xE5,'zpx':0xF5,'abs':0xED,'absx':0xFD,'absy':0xF9,'indx':0xE1,'indy':0xF1},
 'STA': {'zp':0x85,'zpx':0x95,'abs':0x8D,'absx':0x9D,'absy':0x99,'indx':0x81,'indy':0x91},
 'STX': {'zp':0x86,'zpy':0x96,'abs':0x8E},
 'STY': {'zp':0x84,'zpx':0x94,'abs':0x8C},
 'TXS': {'imp':0x9A},'TSX': {'imp':0xBA},'PHA': {'imp':0x48},'PLA': {'imp':0x68},
 'PHP': {'imp':0x08},'PLP': {'imp':0x28},
}
SIZE = {'imp':1,'acc':1,'imm':2,'zp':2,'zpx':2,'zpy':2,'abs':3,'absx':3,'absy':3,'ind':3,'indx':2,'indy':2,'rel':2}

class AsmError(Exception): pass

class Undef(Exception): pass

def strip_comment(line):
    out=[]; q=None
    i=0
    while i < len(line):
        c=line[i]
        if q:
            out.append(c)
            if c==q: q=None
        else:
            if c==';': break
            if c=='"': q='"'
            elif c=="'" and i+2 < len(line) and line[i+2]=="'":
                out.append(line[i:i+3]); i+=3; continue
            out.append(c)
        i+=1
    return ''.join(out).rstrip()

class Asm:
    def __init__(self):
        self.syms={}
        self.zone=0
    def name(self, n):
        if n.startswith('.'): return n+'@'+str(self.zone)
        return n
    # ---------- expressions ----------
    def tokens(self, s):
        toks=[]; i=0
        while i < len(s):
            c=s[i]
            if c.isspace(): i+=1; continue
            if c=='$':
                m=re.match(r'\$[0-9a-fA-F]+', s[i:]); toks.append(('n',int(m.group()[1:],16))); i+=len(m.group()); continue
            if c=='%':
                m=re.match(r'%[01]+', s[i:])
                if m: toks.append(('n',int(m.group()[1:],2))); i+=len(m.group()); continue
            if c.isdigit():
                m=re.match(r'\d+', s[i:]); toks.append(('n',int(m.group()))); i+=len(m.group()); continue
            if c=="'" and i+2 < len(s) and s[i+2]=="'":
                toks.append(('n',ord(s[i+1]))); i+=3; continue
            m=re.match(r'\.?[A-Za-z_][A-Za-z0-9_]*', s[i:])
            if m: toks.append(('id',m.group())); i+=len(m.group()); continue
            if s[i:i+2] in ('<<','>>'): toks.append(('op',s[i:i+2])); i+=2; continue
            if c in '+-*/&|^()<>': toks.append(('op',c)); i+=1; continue
            raise AsmError('bad char in expr: %r'%s)
        return toks
    def eval(self, s):
        self.tk=self.tokens(s); self.ti=0
        v=self.e_or()
        if self.ti!=len(self.tk): raise AsmError('junk in expr: %r'%s)
        return v
    def peek(self): return self.tk[self.ti] if self.ti < len(self.tk) else (None,None)
    def e_or(self):
        v=self.e_xor()
        while self.peek()==('op','|'): self.ti+=1; v|=self.e_xor()
        return v
    def e_xor(self):
        v=self.e_and()
        while self.peek()==('op','^'): self.ti+=1; v^=self.e_and()
        return v
    def e_and(self):
        v=self.e_sh()
        while self.peek()==('op','&'): self.ti+=1; v&=self.e_sh()
        return v
    def e_sh(self):
        v=self.e_add()
        while self.peek() in (('op','<<'),('op','>>')):
            o=self.peek()[1]; self.ti+=1; r=self.e_add()
            v = v<<r if o=='<<' else v>>r
        return v
    def e_add(self):
        v=self.e_mul()
        while self.peek() in (('op','+'),('op','-')):
            o=self.peek()[1]; self.ti+=1; r=self.e_mul()
            v = v+r if o=='+' else v-r
        return v
    def e_mul(self):
        v=self.e_un()
        while self.peek() in (('op','*'),('op','/')):
            o=self.peek()[1]; self.ti+=1; r=self.e_un()
            v = v*r if o=='*' else v//r
        return v
    def e_un(self):
        t=self.peek()
        if t==('op','<'): self.ti+=1; return self.e_un() & 0xFF
        if t==('op','>'): self.ti+=1; return (self.e_un()>>8) & 0xFF
        if t==('op','-'): self.ti+=1; return -self.e_un()
        return self.e_atom()
    def e_atom(self):
        t=self.peek(); self.ti+=1
        if t[0]=='n': return t[1]
        if t==('op','*'): return self.pc
        if t==('op','('):
            v=self.e_or()
            if self.peek()!=('op',')'): raise AsmError('missing )')
            self.ti+=1; return v
        if t[0]=='id':
            n=self.name(t[1])
            if n in self.syms: return self.syms[n]
            raise Undef(n)
        raise AsmError('bad expr')
    def try_eval(self, s):
        try: return self.eval(s)
        except Undef:
            if self.final: raise
            return None
    # ---------- assembly ----------
    def load(self, path, out):
        base=os.path.dirname(path)
        for no,line in enumerate(open(path), 1):
            m=re.match(r'\s*!source\s+"([^"]+)"', line)
            if m: self.load(os.path.join(base, m.group(1)), out); continue
            out.append((path,no,line.rstrip('\n')))
    def run(self, path):
        lines=[]; self.load(path, lines)
        self.decisions={}
        for p in (1,2):
            self.final = (p==2)
            self.pc=0; self.zone=0; self.out={}; self.org=None
            for idx,(f,no,raw) in enumerate(lines):
                try: self.line(idx, raw)
                except (AsmError, Undef) as e:
                    raise AsmError('%s:%d: %s\n  %s'%(f,no,e,raw))
        lo=min(self.out); hi=max(self.out)
        data=bytes(self.out.get(a,0) for a in range(lo,hi+1))
        return lo, data
    def emit(self, *bs):
        for b in bs:
            self.out[self.pc]=b & 0xFF; self.pc+=1
    def define(self, n, v):
        n=self.name(n)
        if self.final and n in self.syms and self.syms[n]!=v and not n.startswith('*'):
            raise AsmError('symbol %s changed %r->%r (phase error)'%(n,self.syms[n],v))
        if not self.final and n in self.syms and n in self.defined_p1:
            raise AsmError('duplicate symbol '+n)
        self.syms[n]=v
        if not self.final: self.defined_p1.add(n)
    def line(self, idx, raw):
        if idx==0 and not self.final: self.defined_p1=set()
        s=strip_comment(raw)
        if not s.strip(): return
        m=re.match(r'^(\.?[A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.+)$', s.strip())
        if m:
            v=self.try_eval(m.group(2))
            if v is None: raise AsmError('forward ref in assignment')
            self.define(m.group(1), v); return
        m=re.match(r'^\*\s*=\s*(.+)$', s.strip())
        if m: self.pc=self.eval(m.group(1)); return
        if not s[0].isspace() and s[0]!='!':
            m=re.match(r'^(\.?[A-Za-z_][A-Za-z0-9_]*):?(.*)$', s)
            self.define(m.group(1), self.pc)
            s=m.group(2)
            if not s.strip(): return
        s=s.strip()
        if s.startswith('!'):
            return self.pseudo(s)
        m=re.match(r'^([A-Za-z]{3})\s*(.*)$', s)
        if not m: raise AsmError('syntax')
        mn=m.group(1).upper(); opnd=m.group(2).strip()
        if mn not in OPS: raise AsmError('unknown mnemonic '+mn)
        modes=OPS[mn]
        if opnd=='' or opnd.upper()=='A':
            mode='acc' if 'acc' in modes else 'imp'
            self.emit(modes[mode]); return
        if 'rel' in modes:
            v=self.try_eval(opnd)
            off=0 if v is None else v-(self.pc+2)
            if self.final and not -128<=off<=127: raise AsmError('branch out of range (%d)'%off)
            self.emit(modes['rel'], off & 0xFF); return
        if opnd.startswith('#'):
            v=self.try_eval(opnd[1:]); v=0 if v is None else v
            if self.final and not -128 <= v <= 255: raise AsmError('immediate out of range')
            self.emit(modes['imm'], v & 0xFF); return
        m=re.match(r'^\((.+)\)\s*,\s*[yY]$', opnd)
        if m:
            v=self.try_eval(m.group(1)); v=0 if v is None else v
            if self.final and v>255: raise AsmError('(zp),y needs zp')
            self.emit(modes['indy'], v); return
        m=re.match(r'^\((.+)\s*,\s*[xX]\)$', opnd)
        if m:
            v=self.try_eval(m.group(1)); v=0 if v is None else v
            if self.final and v>255: raise AsmError('(zp,x) needs zp')
            self.emit(modes['indx'], v); return
        if mn=='JMP' and opnd.startswith('(') and opnd.endswith(')'):
            v=self.try_eval(opnd[1:-1]); v=0 if v is None else v
            self.emit(0x6C, v, v>>8); return
        idxr=''
        m=re.match(r'^(.+),\s*([xXyY])$', opnd)
        if m: opnd=m.group(1).strip(); idxr=m.group(2).lower()
        key=idx
        if not self.final:
            v=self.try_eval(opnd)
            zpm='zp'+idxr; absm='abs'+idxr
            use_zp = v is not None and 0<=v<256 and zpm in modes
            if absm not in modes and not use_zp:
                if zpm in modes and v is None: raise AsmError('zp-only mode with forward ref')
                raise AsmError('bad addressing mode for '+mn)
            self.decisions[key]=zpm if use_zp else absm
            v=0 if v is None else v
        else:
            v=self.eval(opnd)
        mode=self.decisions[key]
        if self.final and mode.startswith('zp') and not 0<=v<256: raise AsmError('zp phase')
        if SIZE[mode]==2: self.emit(modes[mode], v)
        else: self.emit(modes[mode], v, v>>8)
    def pseudo(self, s):
        m=re.match(r'^!(\w+)\s*(.*)$', s); d=m.group(1).lower(); arg=m.group(2).strip()
        if d=='zone': self.zone+=1; return
        if d in ('byte','by','8'):
            for a in self.split(arg):
                v=self.try_eval(a); self.emit(0 if v is None else v)
            return
        if d in ('word','wo','16'):
            for a in self.split(arg):
                v=self.try_eval(a); v=0 if v is None else v; self.emit(v, v>>8)
            return
        if d in ('text','tx'):
            for a in self.split(arg):
                if a.startswith('"'): self.emit(*[ord(c) for c in a[1:-1]])
                else:
                    v=self.try_eval(a); self.emit(0 if v is None else v)
            return
        if d=='fill':
            parts=self.split(arg); n=self.eval(parts[0]); v=self.eval(parts[1]) if len(parts)>1 else 0
            self.emit(*([v]*n)); return
        raise AsmError('unknown pseudo '+d)
    def split(self, arg):
        parts=[]; cur=''; q=False
        i=0
        while i < len(arg):
            c=arg[i]
            if c=='"': q=not q
            if c=="'" and not q and i+2<len(arg) and arg[i+2]=="'":
                cur+=arg[i:i+3]; i+=3; continue
            if c==',' and not q: parts.append(cur.strip()); cur=''
            else: cur+=c
            i+=1
        if cur.strip(): parts.append(cur.strip())
        return parts

if __name__=='__main__':
    a=Asm()
    try:
        lo,data=a.run(sys.argv[1])
    except AsmError as e:
        print('ERROR:', e); sys.exit(1)
    open(sys.argv[2],'wb').write(bytes([lo&0xFF, lo>>8])+data)
    if len(sys.argv)>3:
        with open(sys.argv[3],'w') as f:
            for k,v in sorted(a.syms.items(), key=lambda x:x[1]):
                if '@' not in k: f.write('%-24s $%04X\n'%(k,v))
    print('assembled $%04X-$%04X (%d bytes)'%(lo, lo+len(data)-1, len(data)))
