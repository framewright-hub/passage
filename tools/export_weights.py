"""Exports the weights of a BERT-style ONNX model to weights.bin + weights.json for the Swift CLI.

No onnx package needed: a minimal protobuf reader walks ModelProto.graph.initializer.
Usage: python -I tools/export_weights.py models/bge-small-en-v1.5/model.onnx models/bge-small-en-v1.5 [--list]
"""
import json, os, struct, sys

def varint(b, i):
    r = s = 0
    while True:
        x = b[i]; i += 1
        r |= (x & 0x7F) << s
        if x < 0x80: return r, i
        s += 7

def fields(b, start=0, end=None):
    """Yields (field_number, wire_type, value) for one protobuf message; length-delimited values are (start, end)."""
    i, end = start, len(b) if end is None else end
    while i < end:
        key, i = varint(b, i)
        f, w = key >> 3, key & 7
        if w == 0:
            v, i = varint(b, i)
        elif w == 1:
            v = b[i:i + 8]; i += 8
        elif w == 2:
            n, i = varint(b, i); v = (i, i + n); i += n
        elif w == 5:
            v = b[i:i + 4]; i += 4
        else:
            raise ValueError(f"wire type {w}")
        yield f, w, v

def packed_ints(b, rng):
    out, i = [], rng[0]
    while i < rng[1]:
        v, i = varint(b, i); out.append(v)
    return out

src, outdir = sys.argv[1], sys.argv[2]
b = open(src, "rb").read()
graph = next(v for f, w, v in fields(b) if f == 7)
tensors = []
for f, w, v in fields(b, *graph):
    if f != 5:   # GraphProto.initializer
        continue
    dims, dtype, name, raw, floats = [], None, None, None, []
    for tf, tw, tv in fields(b, *v):
        if tf == 1:
            dims += packed_ints(b, tv) if tw == 2 else [tv]
        elif tf == 2: dtype = tv
        elif tf == 8: name = b[tv[0]:tv[1]].decode()
        elif tf == 9: raw = b[tv[0]:tv[1]]
        elif tf == 4:   # float_data
            floats = list(struct.unpack(f"<{(tv[1]-tv[0])//4}f", b[tv[0]:tv[1]])) if tw == 2 else floats + [struct.unpack("<f", tv)[0]]
        elif tf == 7:   # int64_data
            pass
    tensors.append((name, dims, dtype, raw, floats))

# MatMul weights carry generic names (onnx::MatMul_1525); rename them after the node that uses them,
# e.g. /encoder/layer.0/attention/self/query/MatMul -> encoder.layer.0.attention.self.query.wT (shape in x out)
rename = {}
for f, w, v in fields(b, *graph):
    if f != 1:   # GraphProto.node
        continue
    ins, node, op = [], "", ""
    for nf, nw, nv in fields(b, *v):
        if nf == 1: ins.append(b[nv[0]:nv[1]].decode())
        elif nf == 3: node = b[nv[0]:nv[1]].decode()
        elif nf == 4: op = b[nv[0]:nv[1]].decode()
    if op == "MatMul":
        for i in ins:
            if i.startswith("onnx::MatMul"):
                rename[i] = node.strip("/").replace("/MatMul", "").replace("/", ".") + ".wT"
tensors = [(rename.get(n, n), d, t, r, fl) for n, d, t, r, fl in tensors]

if "--list" in sys.argv:
    for name, dims, dtype, raw, floats in tensors:
        print(dtype, dims, name, len(raw) if raw else len(floats))
    sys.exit()

index, offset = {}, 0
with open(os.path.join(outdir, "weights.bin"), "wb") as out:
    for name, dims, dtype, raw, floats in tensors:
        if dtype != 1:      # only float32 weights are needed
            continue
        data = raw if raw is not None else struct.pack(f"<{len(floats)}f", *floats)
        out.write(data)
        index[name] = {"shape": dims, "offset": offset, "count": len(data) // 4}
        offset += len(data)
json.dump(index, open(os.path.join(outdir, "weights.json"), "w"), indent=0)
print(f"{len(index)} float tensors, {offset/1e6:.1f} MB")
