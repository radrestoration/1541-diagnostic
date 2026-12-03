#!/usr/bin/env python3
"""Packer for the 16 KB ROM build; src/rom/unpack.inc is the matching 6502 unpacker.

The stream mixes whole bytes with flag/length bits (MSB first; a byte of bits is taken
from the stream when its first bit is needed). It starts with a literal run:

  literal run   length, then that many bytes
  after it      bit 0: match at the previous offset (length);  bit 1: new match
  new match     hi, byte, length-1    offset-1 = (hi-1)*128 + byte/2;  hi = 128 ends.
                                      Bit 0 of the byte is the first bit of length-1
  after a match bit 0: literal run;  bit 1: new match

Numbers (all >= 1) are interleaved Elias gamma: starting from 1, "1 b" shifts in b,
"0" ends. The parser keeps the cheapest few ways to reach each position."""

END = 128
BEAM = 24


def cost(n):
    return 2 * n.bit_length() - 1


def matches(data):
    """For each position, (offset, longest length) candidates, nearest first."""
    seen = {}
    for i in range(len(data)):
        found, best = [], 1
        for j in reversed(seen.get(data[i:i + 2], ())):
            n = 2
            while i + n < len(data) and data[j + n] == data[i + n]:
                n += 1
            if n > best:                        # farther is only useful if longer
                found.append((i - j, n))
                best = n
        yield found
        if i + 1 < len(data):
            seen.setdefault(data[i:i + 2], []).append(i)


def parse(data):
    """Cheapest list of ('L', start, length) and ('R'|'M', offset, length)."""
    size = len(data)
    # arrivals[i]: {(offset, in_literals): (bits, run, previous, step)}
    arrivals = [dict() for _ in range(size + 1)]
    arrivals[0][(0, False)] = (0, 0, None, None)

    def offer(at, key, value):
        old = arrivals[at].get(key)
        if old is None or value[0] < old[0]:
            arrivals[at][key] = value

    found = list(matches(data))
    for i in range(size):
        states = sorted(arrivals[i].items(), key=lambda s: s[1][0])[:BEAM]
        arrivals[i] = dict(states)
        for key, (bits, run, _, _) in states:
            offset, literal = key
            if literal:                         # one more literal
                offer(i + 1, key, (bits + 8 + cost(run + 1) - cost(run), run + 1,
                                   (i, key), 'l'))
                if offset and offset <= i:      # repeat the previous offset
                    n = 0
                    while i + n < size and data[i + n - offset] == data[i + n]:
                        n += 1
                        offer(i + n, (offset, False), (bits + 1 + cost(n), 0, (i, key),
                                                       ('R', offset, n)))
            else:
                offer(i + 1, (offset, True), (bits + (1 if i else 0) + 1 + 8, 1,
                                              (i, key), 'l'))
        if i and states:
            key, (bits, _, _, _) = states[0]
            shortest = 2
            for off, longest in found[i]:
                if off > (END - 1) * 128:
                    continue
                head = bits + 1 + cost(((off - 1) >> 7) + 1) + 8 - 1
                lengths = range(shortest, longest + 1)
                if len(lengths) > 40:
                    lengths = list(lengths[:32]) + list(lengths[-8:])
                for n in lengths:
                    offer(i + n, (off, False), (head + cost(n - 1), 0, (i, key),
                                                ('M', off, n)))
                shortest = longest + 1
    key = min(arrivals[size], key=lambda k: arrivals[size][k][0])
    at, steps = size, []
    while at:
        _, _, (previous, pkey), step = arrivals[at][key]
        if step == 'l':
            if steps and steps[-1][0] == 'L':
                steps[-1] = ('L', previous, steps[-1][2] + 1)
            else:
                steps.append(('L', previous, 1))
        else:
            steps.append(step)
        at, key = previous, pkey
    return steps[::-1]


class Writer:
    def __init__(self):
        self.out, self.at, self.free = bytearray(), 0, 0

    def bit(self, b):
        if not self.free:
            self.at, self.free = len(self.out), 8
            self.out.append(0)
        self.free -= 1
        self.out[self.at] |= b << self.free

    def number(self, n, skip_first=False):
        for i in range(n.bit_length() - 2, -1, -1):
            if not (skip_first and i == n.bit_length() - 2):
                self.bit(1)
            self.bit((n >> i) & 1)
        if not (skip_first and n == 1):
            self.bit(0)


def pack(data):
    data = bytes(data)
    w = Writer()
    for index, (kind, a, n) in enumerate(parse(data)):
        if kind == 'L':
            if index:
                w.bit(0)
            w.number(n)
            w.out += data[a:a + n]
        elif kind == 'R':
            w.bit(0)
            w.number(n)
        else:
            w.bit(1)
            w.number(((a - 1) >> 7) + 1)
            w.out.append(((a - 1) & 127) << 1 | (n > 2))
            w.number(n - 1, skip_first=True)
    w.bit(1)
    w.number(END)
    packed = bytes(w.out)
    assert unpack(packed) == data
    return packed


def unpack(packed):
    """Reference decoder, used to check every packed chunk."""
    pos, bits, free = 0, 0, 0
    out = bytearray()

    def byte():
        nonlocal pos
        pos += 1
        return packed[pos - 1]

    def bit():
        nonlocal bits, free
        if not free:
            bits, free = byte(), 8
        free -= 1
        return (bits >> free) & 1

    def number(more=None):
        n = 1
        if more is None:
            more = bit()
        while more:
            n = n * 2 + bit()
            more = bit()
        return n

    def copy(n):
        for _ in range(n):
            out.append(out[-offset])

    offset, state = 0, 'L'
    while True:
        if state == 'L':
            for _ in range(number()):
                out.append(byte())
            if bit():
                state = 'N'
            else:
                copy(number())
                state = 'M'
        elif state == 'N':
            hi = number()
            if hi == END:
                return bytes(out)
            low = byte()
            offset = (hi - 1) * 128 + low // 2 + 1
            copy(number(low & 1) + 1)
            state = 'M'
        else:
            state = 'N' if bit() else 'L'
