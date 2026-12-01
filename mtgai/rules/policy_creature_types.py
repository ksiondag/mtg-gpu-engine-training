"""Complete canonical type domains and the model's creature-type operands."""

from mtgai.rules import policy_schema as p
from mtgai.rules.subtypes import creature_type_model_operands


def model_operands():
    return creature_type_model_operands()


def cuda_operands():
    return (
        "__device__ __constant__ int policy_creature_type_operands[CREATURE_TYPE_ID_COUNT] = {"
        + ", ".join(map(str, model_operands()))
        + "};\n"
    )


class TypeInputs:
    def __init__(self, batch, module):
        self.batch = batch
        self.module = module
        self.domain = batch.torch.empty(
            (batch.games, p.TYPE_QUERY_BLOCKS["words"]),
            dtype=batch.torch.int32,
            device=batch.objects.device,
        )

    def query(self):
        self.batch.module.launch(
            "rules_policy_creature_type_query",
            self.batch._native_arguments(0) + [self.domain],
            self.batch.games,
        )

    def prepare(self, meta, records, offers):
        batch = self.batch
        self.module.launch(
            "policy_creature_type_menu",
            [
                batch.headers,
                batch.stack,
                self.domain,
                meta,
                records,
                offers,
                batch.games,
                batch.slots,
            ],
            batch.games,
        )

    def memory_bytes(self):
        return self.domain.numel() * self.domain.element_size()
