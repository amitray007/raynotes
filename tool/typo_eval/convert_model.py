# Copies tinyfix's 8-bit weights out of the ONNX file, for lib/typo/typo_model.dart.
# usage: convert_model.py wrong-word.onnx out.bin   (needs onnx and numpy)
import struct, sys
import onnx
from onnx import numpy_helper

graph = onnx.load(sys.argv[1]).graph
values = {i.name: numpy_helper.to_array(i) for i in graph.initializer}
out = bytearray()


def section(name, floats, transpose):
    weights = values[name + ".weight_quantized"]
    out.extend(struct.pack("<fii", values[name + ".weight_scale"], values[name + ".weight_zero_point"], len(floats)))
    out.extend(floats.astype("<f4").tobytes())
    out.extend((weights.T if transpose else weights).tobytes())


typed_bonus = values["onnx::Add_480"][:1]
section("embedding", typed_bonus, False)
section("word_bias", typed_bonus, False)
layers = ["reset_gate", "update_gate", "proposal_input", "proposal_state"]
for name in [f"{side}.{layer}" for side in ("left", "right") for layer in layers] + ["mix", "project"]:
    section(name, values[name + ".bias"], True)
open(sys.argv[2], "wb").write(out)
