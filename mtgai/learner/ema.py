"""Exponential moving average of a model's parameters, updated once per window.

As in the Ataraxos reference, the averaged copy is for evaluation only.
"""

import copy

import torch


class EMA:
    def __init__(self, model, decay=0.999):
        self.model = copy.deepcopy(model).eval()
        self.decay = decay
        self.updates = 0
        for parameter in self.model.parameters():
            parameter.requires_grad_(False)

    @torch.no_grad()
    def update(self, model):
        for target, source in zip(self.model.parameters(), model.parameters()):
            target.mul_(self.decay).add_(source, alpha=1 - self.decay)
        self.updates += 1

    def state_dict(self):
        return dict(
            model=self.model.state_dict(), decay=self.decay, updates=self.updates
        )

    def load_state_dict(self, value):
        if value["decay"] != self.decay:
            raise ValueError("EMA decay mismatch")
        self.model.load_state_dict(value["model"])
        self.updates = value["updates"]
