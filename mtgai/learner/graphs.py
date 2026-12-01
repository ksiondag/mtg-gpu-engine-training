"""CUDA graph replay for repeated tensor shapes.

Inference, observation checks and the forward/backward of a training step are
captured once per exact input shape, up to a limit per kind, and replayed after
that. Sampling, Adam and everything else stay in ordinary Python.
"""

import time

import torch

from .frames import model_inputs, validate_frame, validate_values
from .losses import prefiltered_loss


def signature(values):
    return tuple(
        (k, tuple(v.shape), v.dtype, v.device)
        for k, v in sorted(values.items())
        if isinstance(v, torch.Tensor)
    )


class Replay:
    def __init__(self, inputs, body, *, grad=False, pool=None):
        self.inputs = {k: v.detach().clone() for k, v in inputs.items()}
        self.graph = torch.cuda.CUDAGraph()
        stream = torch.cuda.Stream()
        stream.wait_stream(torch.cuda.current_stream())
        # Warm only deterministic tensor work. No optimizer, simulator or actor
        # RNG participates. Dropout is zero in these policies.
        with torch.cuda.stream(stream), torch.set_grad_enabled(grad):
            for _ in range(2):
                body(self.inputs)
        torch.cuda.current_stream().wait_stream(stream)
        with torch.cuda.graph(self.graph, pool=pool), torch.set_grad_enabled(grad):
            self.output = body(self.inputs)

    def __call__(self, inputs):
        if self.inputs:
            torch._foreach_copy_(
                list(self.inputs.values()), [inputs[k] for k in self.inputs]
            )
        self.graph.replay()
        return self.output


class LearnerGraphs:
    """Transient graph caches never enter checkpoints. No padded RNG or updates.

    Storage addresses of parameters are fixed for each model. Loading weights
    in place is supported; replacing a model/storage requires a fresh manager.
    Returned inference/validation tensors are borrowed until the next replay.
    The collector's normal append clones them before another invocation.
    """

    def __init__(
        self, inference_limit=8, training_limit=64, validation_limit=8, setup_limit=4
    ):
        self.inference = {}
        self.training = {}
        self.validation = {}
        self.training_contexts = {}
        self.limits = (inference_limit, training_limit, validation_limit)
        self.training_limits = {False: training_limit, True: setup_limit}
        self.capture_seconds = 0.0
        self.captures = 0
        self.replays = 0
        self.fallbacks = 0

    def obtain(self, cache, key, limit, build, *, count=None):
        if key in cache:
            return cache[key]
        if (len(cache) if count is None else count) >= limit:
            self.fallbacks += 1
            return None
        start = time.perf_counter()
        allocated = torch.cuda.memory_allocated()
        reserved = torch.cuda.memory_reserved()
        result = build()
        torch.cuda.synchronize()
        result.capture_allocated_delta = torch.cuda.memory_allocated() - allocated
        result.capture_reserved_delta = torch.cuda.memory_reserved() - reserved
        self.capture_seconds += time.perf_counter() - start
        self.captures += 1
        cache[key] = result
        return result

    def inference_forward(self, model, inputs, *, validated=False):
        key = (id(model), model.training, model.precision, signature(inputs))
        replay = self.obtain(
            self.inference,
            key,
            self.limits[0],
            lambda: Replay(inputs, lambda x: model.forward_graph(**x)),
        )
        if replay is None:
            return model(**inputs)
        self.replays += 1
        result = replay(inputs)
        if not validated and bool(result["_vocabulary_error"]):
            raise ValueError("Card outside the policy vocabulary")
        # The collector already validated all vocabulary IDs before subsetting.
        return {k: v for k, v in result.items() if not k.startswith("_")}

    def observe(self, frame, printing_ids):
        key = (printing_ids.data_ptr(), signature(frame))

        def build():
            validate_frame(frame, isolate=True, printing_ids=printing_ids)
            return Replay(
                frame,
                lambda f: validate_values(f, isolate=True, printing_ids=printing_ids),
            )

        replay = self.obtain(self.validation, key, self.limits[2], build)
        if replay is None:
            return validate_frame(frame, isolate=True, printing_ids=printing_ids)
        self.replays += 1
        result = replay(frame)
        # Borrow only derived fields: preserve engine handles/metadata ownership.
        return dict(
            frame, **{k: result[k] for k in ("status", "errors", "validation_errors")}
        )

    def train_batch(
        self, model, batch, *, setup, schedule, iteration, optimizer, prefiltered=False
    ):
        # All gameplay rows were filtered globally; do not capture quantile or
        # dynamic indexing, nor replace actual partial batches with padding.
        if (
            not setup
            and not prefiltered
            and ("training_mask" not in batch or not bool(batch["training_mask"].all()))
        ):
            self.fallbacks += 1
            return None
        inputs = {k: v for k, v in batch.items() if isinstance(v, torch.Tensor)}
        inputs["graph_temperature"] = batch["advantages"].new_tensor(
            schedule.at(iteration)["move_temperature"]
        )
        key = (id(model), setup, model.precision, signature(inputs))

        def build():
            if id(model) not in self.training_contexts:
                self.training_contexts[id(model)] = TrainingContext(model)
            return TrainingReplay(
                model, inputs, setup, schedule, self.training_contexts[id(model)]
            )

        replay = self.obtain(
            self.training,
            key,
            self.training_limits[setup],
            build,
            count=sum(k[1] == setup for k in self.training),
        )
        if replay is None:
            return None
        self.replays += 1
        return replay.step(inputs, optimizer)

    def buffers(self):
        for cache in (self.inference, self.validation):
            for replay in cache.values():
                yield (replay.inputs, replay.output)
        for replay in self.training.values():
            yield (replay.work.inputs, replay.work.output)
        for ctx in self.training_contexts.values():
            yield (ctx.grads, ctx.before, ctx.diagnostics.output)


class TrainingContext:
    def __init__(self, model):
        self.params = list(model.parameters())
        self.grads = [torch.zeros_like(p) for p in self.params]
        self.before = [p.detach().clone() for p in self.params]
        self.pool = torch.cuda.graph_pool_handle()
        self.diagnostics = Replay(
            {},
            lambda x: dict(
                delta=torch.stack(
                    [
                        (p - old).detach().square().sum()
                        for p, old in zip(self.params, self.before)
                    ]
                )
                .sum()
                .sqrt()
            ),
        )


class TrainingReplay:
    def __init__(self, model, inputs, setup, schedule, context):
        self.model = model
        self.params = context.params
        original_grads = [p.grad for p in self.params]
        saved_grads = [g.clone() if g is not None else None for g in original_grads]
        self.grads = context.grads
        self.before = context.before
        self.diagnostics = context.diagnostics
        for p, g in zip(self.params, self.grads):
            p.grad = g

        def body(x):
            torch._foreach_zero_(self.grads)
            prediction = model.forward_graph(**model_inputs(x))
            loss, parts = prefiltered_loss(
                prediction,
                x,
                setup=setup,
                schedule=schedule,
                temperature=x["graph_temperature"],
            )
            loss.backward()
            norm = torch.nn.utils.clip_grad_norm_(
                self.params,
                schedule.setup_grad_norm if setup else schedule.move_grad_norm,
                error_if_nonfinite=False,
            )
            torch._foreach_copy_(self.before, [p.detach() for p in self.params])
            self.names = tuple(parts)
            metrics = torch.stack([v.detach().float() for v in parts.values()])
            checks = torch.stack(
                (loss.detach(), norm.detach(), prediction["_vocabulary_error"].float())
            )
            return dict(metrics=metrics, checks=checks)

        try:
            self.work = Replay(inputs, body, grad=True, pool=context.pool)
        finally:
            for p, g, saved in zip(self.params, original_grads, saved_grads):
                p.grad = g
                if g is not None:
                    g.copy_(saved)

    def step(self, inputs, optimizer):
        for p, g in zip(self.params, self.grads):
            p.grad = g
        result = self.work(inputs)
        loss, norm, unknown = result["checks"].cpu().tolist()
        if unknown:
            raise ValueError("Card outside the policy vocabulary")
        if not __import__("math").isfinite(loss):
            raise ValueError("Nonfinite loss")
        if not __import__("math").isfinite(norm):
            raise RuntimeError("Nonfinite gradient norm")
        optimizer.step()
        self.model._rule_cache = None
        delta = self.diagnostics({})["delta"]
        values = torch.cat((delta.reshape(1), result["metrics"])).cpu().tolist()
        return values[0], norm, dict(zip(self.names, values[1:]))
