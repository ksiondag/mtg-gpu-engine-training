"""The two policy networks: gameplay moves, and draft picks plus deck building.

Both read cards the same way: an identity embedding plus printed facts, exact
costs and hashed rules-text words from :mod:`mtgai.learner.catalog`. Each
choice is scored by a dot product between the board summary and the
candidate's embedding, and each network also predicts the game outcome
(loss/draw/win).
"""

from dataclasses import dataclass
import hashlib
import math
import re

import torch
from torch import nn

from mtgai.learner.catalog import COST_FIELDS

FEATURES = 16
FACTS = 24
RULE_BUCKETS = 4096


@dataclass
class ModelConfig:
    width: int = 64
    heads: int = 4
    layers: int = 2
    max_tokens: int = 512


def rule_words(text):
    """Hashed words and adjacent word pairs of one card's text."""
    tokens = re.findall(r"\w+|[^\w\s]", text.lower())
    grams = tokens + [" ".join(pair) for pair in zip(tokens, tokens[1:])]
    words = [
        1
        + int.from_bytes(hashlib.sha256(gram.encode()).digest()[:4], "little")
        % (RULE_BUCKETS - 1)
        for gram in grams
    ]
    return words or [0]


class PolicyValue(nn.Module):
    """Gameplay network: a transformer over the visible board and hand."""

    setup = False

    def __init__(self, catalog, *, config, precision="bfloat16", positions=True):
        super().__init__()
        self.config = config
        self.set_precision(precision)
        width = config.width
        printings = [0] + catalog.printings
        self.register_buffer("printing_ids", torch.tensor(printings, dtype=torch.long))
        self.card = nn.Embedding(len(printings), width, padding_idx=0)
        facts = [[0.0] * FACTS] + [catalog.card_facts(p) for p in catalog.printings]
        self.register_buffer("card_facts", torch.tensor(facts))
        self.fact_projection = nn.Linear(FACTS, width, bias=False)
        words = []
        offsets = [0]
        for printing in printings:
            words.extend(rule_words(catalog.model_text(printing) if printing else ""))
            offsets.append(len(words))
        self.register_buffer("rule_tokens", torch.tensor(words, dtype=torch.long))
        self.register_buffer("rule_offsets", torch.tensor(offsets, dtype=torch.long))
        self.rules = nn.EmbeddingBag(
            RULE_BUCKETS, width, mode="mean", padding_idx=0, include_last_offset=True
        )
        self.features = nn.Linear(FEATURES, width)
        self.context = nn.Linear(FEATURES, width)
        if positions:
            self.positions = nn.Embedding(config.max_tokens, width)
        layer = nn.TransformerEncoderLayer(
            width,
            config.heads,
            4 * width,
            dropout=0,
            activation="gelu",
            batch_first=True,
            norm_first=True,
        )
        self.transformer = nn.TransformerEncoder(
            layer, config.layers, enable_nested_tensor=False
        )
        self.norm = nn.LayerNorm(width)
        self.query = nn.Linear(width, width)
        self.key = nn.Linear(width, width)
        self.outcome = nn.Linear(width, 3)
        if self.setup:
            self.entropy = nn.Linear(width, 1)
        costs = [[0] * len(COST_FIELDS)] + [
            catalog.cost_facts(p) for p in catalog.printings
        ]
        self.register_buffer("cost_facts", torch.tensor(costs, dtype=torch.float32))
        self.cost_projection = nn.Linear(len(COST_FIELDS), width, bias=False)
        nn.init.zeros_(self.cost_projection.weight)

    def set_precision(self, precision):
        if precision not in ("float32", "bfloat16"):
            raise ValueError("Unknown neural precision")
        self.precision = precision
        self._rule_cache = None
        return self

    def autocast(self):
        return torch.autocast(
            "cuda",
            dtype=torch.bfloat16,
            enabled=self.precision == "bfloat16",
            cache_enabled=False,
        )

    def rule_embeddings(self):
        """Per-card text embeddings, cached between weight updates at inference."""
        if torch.is_grad_enabled():
            return self.rules(self.rule_tokens, self.rule_offsets)
        stamp = (
            self.rules.weight._version,
            self.rule_tokens._version,
            self.rule_offsets._version,
            self.rules.weight.device,
            self.rules.weight.dtype,
            self.precision,
        )
        cached = self._rule_cache
        if cached is None or cached[0] != stamp:
            cached = (stamp, self.rules(self.rule_tokens, self.rule_offsets))
            self._rule_cache = cached
        return cached[1]

    def train(self, mode=True):
        self._rule_cache = None
        return super().train(mode)

    def vocabulary_indices(self, ids):
        indices = torch.searchsorted(self.printing_ids, ids.contiguous())
        unknown = (indices >= len(self.printing_ids)) | (
            self.printing_ids[indices.clamp_max(len(self.printing_ids) - 1)] != ids
        )
        return indices, unknown

    def card_tokens(self, indices, rules, costs):
        return (
            self.card(indices)
            + self.fact_projection(self.card_facts[indices])
            + rules[indices]
            + costs[indices]
        )

    def forward(self, **inputs):
        with self.autocast():
            return self._forward(**inputs, graph=False)

    def forward_graph(self, **inputs):
        """For CUDA graph capture: reads current weights, reports unknown cards."""
        with self.autocast():
            return self._forward(**inputs, graph=True)

    def _lookup(self, cards, candidate_cards, graph):
        rules = (
            self.rules(self.rule_tokens, self.rule_offsets)
            if graph
            else self.rule_embeddings()
        )
        costs = self.cost_projection(self.cost_facts)
        indices, card_unknown = self.vocabulary_indices(cards)
        candidates, candidate_unknown = self.vocabulary_indices(candidate_cards)
        unknown = card_unknown.any() | candidate_unknown.any()
        return rules, costs, indices, candidates, unknown

    def _forward(
        self,
        cards,
        features,
        token_mask,
        context,
        candidate_cards,
        candidate_features,
        candidate_mask,
        *,
        graph,
    ):
        rules, costs, indices, candidates, unknown = self._lookup(
            cards, candidate_cards, graph
        )
        if graph:
            indices = indices.clamp_max(len(self.printing_ids) - 1)
            candidates = candidates.clamp_max(len(self.printing_ids) - 1)
        elif unknown:
            raise ValueError("Card outside the policy vocabulary")
        x = self.card_tokens(indices, rules, costs) + self.features(features)
        x = torch.cat((self.context(context).unsqueeze(1), x), 1)
        mask = torch.cat(
            (
                torch.ones(
                    (len(token_mask), 1), device=token_mask.device, dtype=torch.bool
                ),
                token_mask,
            ),
            1,
        )
        if x.shape[1] > self.config.max_tokens:
            raise ValueError("Observation exceeds the transformer capacity")
        x = x + self.positions(torch.arange(x.shape[1], device=x.device))
        state = self.norm(self.transformer(x, src_key_padding_mask=~mask))[:, 0]
        keys = self.key(
            self.card_tokens(candidates, rules, costs)
            + self.features(candidate_features)
        )
        logits = (keys * self.query(state).unsqueeze(1)).sum(-1) / math.sqrt(
            self.config.width
        )
        result = dict(
            log_probs=logits.masked_fill(~candidate_mask, -1e9).log_softmax(-1),
            outcome=self.outcome(state).softmax(-1),
        )
        if graph:
            result["_vocabulary_error"] = unknown
        return result


SIZE_BUDGET = 114
LAND_BUDGET = 115


class SetupPolicy(PolicyValue):
    """Draft picks and deck building, over the player's whole pool at once.

    No position embeddings: every pool card and chosen count is visible
    together. Deck-building candidates are quantities (0..capacity), each with
    its own embedding; deck size and land count have separate tables.
    """

    setup = True

    def __init__(self, catalog, *, config, capacity=64, precision="bfloat16"):
        super().__init__(catalog, config=config, precision=precision, positions=False)
        if type(capacity) is not int or not 40 <= capacity <= 64:
            raise ValueError("Deck capacity must be 40..64")
        self.capacity = capacity
        self.quantity = nn.Embedding(capacity + 1, config.width)
        self.register_buffer("count_schema_version", torch.tensor(2))
        self.size_quantity = nn.Embedding(capacity + 1, config.width)
        self.land_quantity = nn.Embedding(capacity + 1, config.width)

    def quantity_keys(self, candidate_embeddings, candidate_features):
        quantity = candidate_features[..., 1].long().clamp(0, self.capacity)
        family = candidate_features[..., 0]
        embedded = self.quantity(quantity)
        embedded = torch.where(
            (family == SIZE_BUDGET)[..., None], self.size_quantity(quantity), embedded
        )
        embedded = torch.where(
            (family == LAND_BUDGET)[..., None], self.land_quantity(quantity), embedded
        )
        return self.key(
            candidate_embeddings + self.features(candidate_features) + embedded
        )

    def _forward(
        self,
        cards,
        features,
        token_mask,
        context,
        candidate_cards,
        candidate_features,
        candidate_mask,
        *,
        graph,
    ):
        rules, costs, indices, candidates, unknown = self._lookup(
            cards, candidate_cards, graph
        )
        quantities = candidate_features[..., 1]
        bad_quantities = candidate_mask & (
            (quantities < 0)
            | (quantities > self.capacity)
            | (quantities != quantities.floor())
        )
        unknown = unknown | bad_quantities.any()
        if not graph and unknown:
            raise ValueError("Card or quantity outside the policy vocabulary")
        indices = indices.clamp_max(len(self.printing_ids) - 1)
        candidates = candidates.clamp_max(len(self.printing_ids) - 1)
        tokens = self.card_tokens(indices, rules, costs) + self.features(features)
        tokens = torch.cat((self.context(context).unsqueeze(1), tokens), 1)
        mask = torch.cat(
            (
                torch.ones((len(cards), 1), dtype=torch.bool, device=cards.device),
                token_mask,
            ),
            1,
        )
        if tokens.shape[1] > self.config.max_tokens:
            raise ValueError("Pool exceeds the transformer capacity")
        state = self.norm(
            self.transformer(tokens, src_key_padding_mask=~mask, is_causal=False)
        )[:, 0]
        keys = self.quantity_keys(
            self.card_tokens(candidates, rules, costs), candidate_features
        )
        logits = (keys * self.query(state).unsqueeze(1)).sum(-1) / math.sqrt(
            self.config.width
        )
        result = dict(
            log_probs=logits.masked_fill(~candidate_mask, -1e9).log_softmax(-1),
            outcome=self.outcome(state).softmax(-1),
            entropy=self.entropy(state).squeeze(-1),
        )
        if graph:
            result["_vocabulary_error"] = unknown
        return result
