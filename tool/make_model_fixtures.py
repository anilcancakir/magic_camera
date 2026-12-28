#!/usr/bin/env python3
"""Writes the tiny detection models that the tests load, one for each file format.

    pip install coremltools ai-edge-litert numpy flatbuffers
    python3 tool/make_model_fixtures.py

Each takes an RGB picture of 128 by 96 and answers `[1, 2, 8]`: in the first row the bounds of
the red area as `x1, y1, x2, y2` in pixels of the input, its score (1 with red, 0 without), the
class 1 and two further numbers that a reader ignores; the second row has the score 0. So a test
sees whether a picture reached the model the right way up, scaled whole and not cut.
"""

from __future__ import annotations

import shutil
import tarfile
import tempfile
from pathlib import Path

import coremltools as ct
import flatbuffers
import numpy as np
from ai_edge_litert import schema_py_generated as tfl
from ai_edge_litert.interpreter import Interpreter
from coremltools.converters.mil import Builder as mb

WIDTH, HEIGHT = 128, 96
TARGET = Path(__file__).resolve().parent.parent / 'test' / 'fixtures' / 'objects'

# Red minus green minus blue above this is red: grey and white are far below.
RED = 0.5


def program():
    """The model as a Core ML program."""

    @mb.program(input_specs=[mb.TensorSpec(shape=(1, 3, HEIGHT, WIDTH))])
    def red_area(image):
        weights = np.array([1, -1, -1], dtype=np.float32).reshape(1, 3, 1, 1)
        redness = mb.reduce_sum(x=mb.mul(x=image, y=weights), axes=[1], keep_dims=False)
        mask = mb.cast(x=mb.greater(x=redness, y=np.float32(RED)), dtype='fp32')
        found = []
        for axis, length in ((1, WIDTH), (2, HEIGHT)):
            line = mb.reduce_max(x=mask, axes=[axis], keep_dims=False)
            places = np.arange(length, dtype=np.float32).reshape(1, length)
            # Where there is none, the far side for the lowest and 0 for the highest.
            none = mb.mul(x=mb.sub(x=np.float32(1), y=line), y=np.float32(length))
            low = mb.reduce_min(x=mb.add(x=mb.mul(x=line, y=places), y=none), axes=[1], keep_dims=True)
            high = mb.reduce_max(x=mb.mul(x=line, y=places + 1), axes=[1], keep_dims=True)
            found.append((low, high))
        (x1, x2), (y1, y2) = found
        score = mb.reduce_max(x=mask, axes=[1, 2], keep_dims=False)
        score = mb.reshape(x=score, shape=[1, 1])
        rest = np.array([[1, 7, 7]], dtype=np.float32)
        row = mb.concat(values=[x1, y1, x2, y2, score, rest], axis=1)
        empty = np.zeros((1, 8), dtype=np.float32)
        return mb.reshape(x=mb.concat(values=[row, empty], axis=0), shape=[1, 2, 8], name='detections')

    return red_area


def core_ml(kind: str):
    """An `.mlmodel` answers float32, an `.mlpackage` float16."""
    return ct.convert(
        program(),
        source='milinternal',
        convert_to=kind,
        inputs=[ct.ImageType(name='image', shape=(1, 3, HEIGHT, WIDTH), scale=1 / 255)],
        minimum_deployment_target=ct.target.iOS15 if kind == 'mlprogram' else ct.target.iOS14,
    )


class Graph:
    """A TFLite model, built tensor by tensor."""

    def __init__(self):
        self.tensors: list[tfl.TensorT] = []
        self.buffers: list[tfl.BufferT] = [tfl.BufferT()]
        self.operators: list[tfl.OperatorT] = []
        self.codes: list[int] = []

    def tensor(self, shape, value=None, kind=tfl.TensorType.FLOAT32) -> int:
        tensor = tfl.TensorT()
        tensor.shape = list(shape)
        tensor.type = kind
        tensor.name = f't{len(self.tensors)}'
        tensor.buffer = 0
        if value is not None:
            buffer = tfl.BufferT()
            buffer.data = list(np.asarray(value).tobytes())
            tensor.buffer = len(self.buffers)
            self.buffers.append(buffer)
        self.tensors.append(tensor)
        return len(self.tensors) - 1

    def constant(self, value) -> int:
        array = np.asarray(value)
        kind = tfl.TensorType.INT32 if array.dtype == np.int32 else tfl.TensorType.FLOAT32
        return self.tensor(array.shape, array, kind)

    def op(self, code, inputs, shape, options=None, options_type=0, kind=tfl.TensorType.FLOAT32) -> int:
        if code not in self.codes:
            self.codes.append(code)
        operator = tfl.OperatorT()
        operator.opcodeIndex = self.codes.index(code)
        operator.inputs = inputs
        operator.outputs = [self.tensor(shape, kind=kind)]
        if options is not None:
            operator.builtinOptions = options
            operator.builtinOptionsType = options_type
        self.operators.append(operator)
        return operator.outputs[0]

    def reduce(self, code, value, axes, shape, keep=False) -> int:
        options = tfl.ReducerOptionsT()
        options.keepDims = keep
        axis = self.constant(np.array(axes, dtype=np.int32))
        return self.op(code, [value, axis], shape, options, tfl.BuiltinOptions.ReducerOptions)

    def concat(self, values, axis, shape) -> int:
        options = tfl.ConcatenationOptionsT()
        options.axis = axis
        code = tfl.BuiltinOperator.CONCATENATION
        return self.op(code, values, shape, options, tfl.BuiltinOptions.ConcatenationOptions)

    def bytes(self, inputs, outputs) -> bytes:
        graph = tfl.SubGraphT()
        graph.tensors = self.tensors
        graph.operators = self.operators
        graph.inputs = inputs
        graph.outputs = outputs
        model = tfl.ModelT()
        model.version = 3
        model.subgraphs = [graph]
        model.buffers = self.buffers
        model.operatorCodes = []
        for code in self.codes:
            operator = tfl.OperatorCodeT()
            operator.builtinCode = code
            operator.deprecatedBuiltinCode = min(code, 127)
            model.operatorCodes.append(operator)
        builder = flatbuffers.Builder(0)
        builder.Finish(model.Pack(builder), file_identifier=b'TFL3')
        return bytes(builder.Output())


def tflite() -> bytes:
    op = tfl.BuiltinOperator
    graph = Graph()
    image = graph.tensor((1, 3, HEIGHT, WIDTH))
    weights = graph.constant(np.array([1, -1, -1], dtype=np.float32).reshape(1, 3, 1, 1))
    weighted = graph.op(op.MUL, [image, weights], (1, 3, HEIGHT, WIDTH))
    redness = graph.reduce(op.SUM, weighted, [1], (1, HEIGHT, WIDTH))
    greater = graph.op(op.GREATER, [redness, graph.constant(np.float32(RED))], (1, HEIGHT, WIDTH),
                       kind=tfl.TensorType.BOOL)
    mask = graph.op(op.CAST, [greater], (1, HEIGHT, WIDTH))
    found = []
    for axis, length in ((1, WIDTH), (2, HEIGHT)):
        line = graph.reduce(op.REDUCE_MAX, mask, [axis], (1, length))
        places = np.arange(length, dtype=np.float32).reshape(1, length)
        one = graph.constant(np.float32(1))
        none = graph.op(op.MUL, [graph.op(op.SUB, [one, line], (1, length)), graph.constant(np.float32(length))],
                        (1, length))
        lows = graph.op(op.ADD, [graph.op(op.MUL, [line, graph.constant(places)], (1, length)), none], (1, length))
        low = graph.reduce(op.REDUCE_MIN, lows, [1], (1, 1), keep=True)
        highs = graph.op(op.MUL, [line, graph.constant(places + 1)], (1, length))
        high = graph.reduce(op.REDUCE_MAX, highs, [1], (1, 1), keep=True)
        found.append((low, high))
    (x1, x2), (y1, y2) = found
    score = graph.reduce(op.REDUCE_MAX, mask, [1, 2], (1,))
    options = tfl.ReshapeOptionsT()
    options.newShape = [1, 1]
    score = graph.op(op.RESHAPE, [score, graph.constant(np.array([1, 1], dtype=np.int32))], (1, 1), options,
                     tfl.BuiltinOptions.ReshapeOptions)
    rest = graph.constant(np.array([[1, 7, 7]], dtype=np.float32))
    row = graph.concat([x1, y1, x2, y2, score, rest], 1, (1, 8))
    both = graph.concat([row, graph.constant(np.zeros((1, 8), dtype=np.float32))], 0, (2, 8))
    options = tfl.ReshapeOptionsT()
    options.newShape = [1, 2, 8]
    answer = graph.op(op.RESHAPE, [both, graph.constant(np.array([1, 2, 8], dtype=np.int32))], (1, 2, 8), options,
                      tfl.BuiltinOptions.ReshapeOptions)
    return graph.bytes([image], [answer])


def check_tflite(model: bytes) -> None:
    interpreter = Interpreter(model_content=model)
    interpreter.allocate_tensors()
    image = np.full((1, 3, HEIGHT, WIDTH), 114 / 255, dtype=np.float32)
    image[0, :, 20:50, 30:90] = np.array([1, 0, 0], dtype=np.float32).reshape(3, 1, 1)
    interpreter.set_tensor(interpreter.get_input_details()[0]['index'], image)
    interpreter.invoke()
    rows = interpreter.get_tensor(interpreter.get_output_details()[0]['index'])
    assert rows[0, 0].tolist()[:6] == [30, 20, 90, 50, 1, 1], rows
    assert rows[0, 1, 4] == 0, rows


def main() -> None:
    TARGET.mkdir(parents=True, exist_ok=True)

    model = tflite()
    check_tflite(model)
    (TARGET / 'red_area.tflite').write_bytes(model)

    core_ml('neuralnetwork').save(str(TARGET / 'red_area.mlmodel'))

    with tempfile.TemporaryDirectory() as directory:
        package = Path(directory) / 'red_area.mlpackage'
        core_ml('mlprogram').save(str(package))

        def plain(entry: tarfile.TarInfo) -> tarfile.TarInfo:
            entry.uid = entry.gid = entry.mtime = 0
            entry.uname = entry.gname = ''
            return entry

        with tarfile.open(TARGET / 'red_area.mlpackage.tar', 'w', format=tarfile.USTAR_FORMAT) as archive:
            archive.add(package, arcname=package.name, filter=plain)
        shutil.rmtree(package)


if __name__ == '__main__':
    main()
