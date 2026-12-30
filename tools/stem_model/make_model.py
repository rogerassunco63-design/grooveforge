"""Makes the file of the network that splits songs (StemSeparator.kt).

    pip install onnx MNN
    python tools/stem_model/make_model.py android/app/src/main/assets/stems.mnn

Too large for the repository, it is made before the app is built.
"""

import hashlib
import pathlib
import subprocess
import sys
import tempfile
import urllib.request

import onnx

# HTDemucs with six sources, by Meta, MIT, as exported by the AudioWeb project:
# its spectrograms are computed outside the network.
SOURCE = (
    "https://huggingface.co/Andremi/audioweb-models/resolve/main/"
    "demucs_htdemucs_6s_s78_fp16w_ca.onnx"
)
SHA256 = "05079e586874d966ceb1b8bca286f38f78d5602ed2c51d475a4092839891e0d5"


def simplify_deviations(model):
    """Takes the standard deviations of the input over n samples, not n - 1.

    With 700 000 of them it changes nothing one can hear. But the network
    multiplies by n first, and that product does not fit in half precision.
    """
    makers = {name: node for node in model.graph.node for name in node.output}
    removed = 0
    for division in [n for n in model.graph.node if n.op_type == "Div"]:
        product = makers.get(division.input[0])
        if product is None or product.op_type != "Mul":
            continue
        means = [
            name
            for name in product.input
            if name in makers and makers[name].op_type == "ReduceMean"
        ]
        if not means:
            continue
        for node in model.graph.node:
            for index, name in enumerate(node.input):
                if name == division.output[0]:
                    node.input[index] = means[0]
        model.graph.node.remove(division)
        model.graph.node.remove(product)
        removed += 1
    # One for the wave, one for the spectrogram.
    assert removed == 2, removed


def main(target):
    data = urllib.request.urlopen(SOURCE).read()
    assert hashlib.sha256(data).hexdigest() == SHA256, "not the file expected"
    model = onnx.load_from_string(data)
    simplify_deviations(model)
    onnx.checker.check_model(model)
    target.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as folder:
        source = pathlib.Path(folder) / "stems.onnx"
        onnx.save(model, source)
        subprocess.run(
            ["mnnconvert", "-f", "ONNX", "--modelFile", source, "--MNNModel",
             target, "--bizCode", "MNN", "--fp16"],
            check=True,
        )
    assert target.stat().st_size > 50_000_000, "the conversion failed"


if __name__ == "__main__":
    main(pathlib.Path(sys.argv[1]))
