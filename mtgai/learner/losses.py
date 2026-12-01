"""Losses and the hyperparameter schedule, following the Ataraxos reference.

A clipped policy-ratio loss with advantages, a categorical outcome loss,
a penalty for moving away from the collecting policy, and for gameplay a
pull toward a uniform structured prior whose weight decays over training.
The setup policy also predicts its own future entropy.
"""

from dataclasses import dataclass

import torch
from torch.nn import functional as F

OUTCOMES = (-1.0, 0.0, 1.0)


@dataclass
class Schedule:
    # Authors' RLConfig power laws, indexed by training iteration.
    setup_lr: float = 5e-5
    setup_temperature_coef: float = 0.1
    move_temperature_coef: float = 0.05
    temperature_decay: float = 0.3
    collection_kl: float = 0.1
    clip: float = 0.2
    td_lambda: float = 0.8
    advantage_lambda: float = 0.5
    setup_grad_norm: float = 0.5
    move_grad_norm: float = 0.267
    advantage_filter_quantile: float = 0.75
    advantage_filter_floor: float = 0.01

    def at(self, iteration):
        n = iteration + 1
        if n < 1:
            raise ValueError("Negative training iteration")
        return dict(
            setup_lr=self.setup_lr,
            move_lr=max(5e-6, min(1e-4, 0.5 * n**-1.1)),
            setup_temperature=max(
                0.001,
                min(1.0, self.setup_temperature_coef * n**-self.temperature_decay),
            ),
            move_temperature=max(
                0.001, min(0.1, self.move_temperature_coef * n**-self.temperature_decay)
            ),
        )


def damped_loss(prediction, batch, *, setup, schedule, decisions):
    logp = prediction["log_probs"].float()
    old = batch["log_probs"]
    mask = batch["candidate_mask"]
    probabilities = logp.exp() * mask
    selected = batch["actions"][:, None]
    ratio = (logp.gather(-1, selected) - old.gather(-1, selected)).exp().squeeze(-1)
    adv = batch["advantages"].detach()
    clipped = ratio.clamp(1 - schedule.clip, 1 + schedule.clip)
    keep = torch.ones_like(adv, dtype=torch.bool)
    if not setup and "training_mask" in batch:
        keep = batch["training_mask"]
        if not keep.any():
            return None, {"filtered": len(adv)}
    elif not setup and len(adv):
        threshold = max(
            schedule.advantage_filter_floor,
            adv.abs().quantile(schedule.advantage_filter_quantile).item(),
        )
        keep = adv.abs() >= threshold
        # No manufactured training signal when every advantage is negligible.
        if not keep.any():
            return None, {"filtered": len(adv)}
    policy = -torch.minimum(ratio * adv, clipped * adv)[keep].mean()
    collection_kl = (probabilities * (logp - old)).sum(-1)[keep].mean()
    value = (
        -(
            batch["returns"].detach()
            * prediction["outcome"].float().clamp_min(1e-9).log()
        )
        .sum(-1)[keep]
        .mean()
    )
    parts = dict(policy=policy, value=value, collection_kl=collection_kl)
    loss = (
        policy
        + (0.5 if setup else 1.0) * value
        + schedule.collection_kl * collection_kl
    )
    if setup:
        ent_loss = F.mse_loss(
            prediction["entropy"].float()[keep], batch["entropy_returns"][keep].detach()
        )
        parts["entropy_prediction"] = ent_loss
        loss = loss + ent_loss
    else:
        prior_kl = (
            (probabilities * (logp - batch["prior_log_probs"])).sum(-1)[keep].mean()
        )
        parts["prior_kl"] = prior_kl
        loss = loss + schedule.at(decisions)["move_temperature"] * prior_kl
    parts["loss"] = loss
    parts["kept"] = keep.sum()
    measured = (
        torch.stack([v.detach().to(dtype=torch.float32) for v in parts.values()])
        .cpu()
        .tolist()
    )
    return loss, dict(zip(parts, measured))


def prefiltered_loss(prediction, batch, *, setup, schedule, temperature):
    """Tensor-only identical loss for already selected, nonempty optimizer rows.

    Filtering and shuffle remain outside capture at the original population
    boundary. This never manufactures a row for an empty filtered minibatch.
    """
    logp = prediction["log_probs"].float()
    old = batch["log_probs"]
    adv = batch["advantages"].detach()
    probabilities = logp.exp() * batch["candidate_mask"]
    selected = batch["actions"][:, None]
    ratio = (logp.gather(-1, selected) - old.gather(-1, selected)).exp().squeeze(-1)
    policy = -torch.minimum(
        ratio * adv, ratio.clamp(1 - schedule.clip, 1 + schedule.clip) * adv
    ).mean()
    collection_kl = (probabilities * (logp - old)).sum(-1).mean()
    value = (
        -(
            batch["returns"].detach()
            * prediction["outcome"].float().clamp_min(1e-9).log()
        )
        .sum(-1)
        .mean()
    )
    parts = dict(policy=policy, value=value, collection_kl=collection_kl)
    loss = (
        policy
        + (0.5 if setup else 1.0) * value
        + schedule.collection_kl * collection_kl
    )
    if setup:
        ent = F.mse_loss(
            prediction["entropy"].float(), batch["entropy_returns"].detach()
        )
        parts["entropy_prediction"] = ent
        loss = loss + ent
    else:
        prior_kl = (probabilities * (logp - batch["prior_log_probs"])).sum(-1).mean()
        parts["prior_kl"] = prior_kl
        loss = loss + temperature * prior_kl
    parts["loss"] = loss
    parts["kept"] = torch.full((), len(adv), device=loss.device, dtype=loss.dtype)
    return loss, parts
