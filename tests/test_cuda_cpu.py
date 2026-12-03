"""CUDA kernels compiled as C++ and run on the CPU.

These need a C++ compiler and PyTorch, not a GPU.
"""

import shutil

import pytest

torch = pytest.importorskip("torch")
pytestmark = pytest.mark.skipif(shutil.which("g++") is None, reason="needs g++")

KERNELS = r"""
extern "C" __global__ void ballot(int *out, int games) {
    int thread = blockIdx.x * blockDim.x + threadIdx.x;
    int game = thread / 32, lane = thread % 32;
    if (game >= games) {
        return;
    }
    unsigned int odd = __ballot_sync(0xffffffffU, lane & 1);
    unsigned int low = __ballot_sync(0xffffffffU, lane < game + 1);
    __syncwarp();
    out[thread * 3] = int(odd);
    out[thread * 3 + 1] = int(low);
    out[thread * 3 + 2] = __popc(low & ((1U << lane) - 1U));
}

extern "C" __global__ void shared_sum(const float *in, float *out, int n) {
    __shared__ float values[128];
    int t = threadIdx.x;
    values[t] = in[blockIdx.x * blockDim.x + t];
    __syncthreads();
    if (t == 0) {
        float total = 0;
        for (int i = 0; i < blockDim.x; ++i) {
            total += values[i];
        }
        out[blockIdx.x] = total;
    }
}

// Every lane reads a word, then lane 0 changes it before the next sync. In a
// lockstep warp all lanes see the old value.
extern "C" __global__ void read_then_write(int *word, int *seen) {
    int lane = threadIdx.x;
    seen[lane] = word[0];
    if (lane == 0) {
        word[0] += 1;
    }
    __syncwarp();
}

extern "C" __global__ void diverge(int *out) {
    int lane = threadIdx.x;
    if (lane & 1) {
        out[lane] = __ballot_sync(0xffffffffU, 1);
    } else {
        out[lane] = __ballot_sync(0xffffffffU, 0);
    }
}
"""


@pytest.fixture(scope="module")
def module(tmp_path_factory):
    from mtgai.cuda.cpu import CpuModule

    return CpuModule(KERNELS, cache_dir=tmp_path_factory.mktemp("cpu"))


def test_kernel_signatures_are_read_from_the_source():
    from mtgai.cuda.cpu import kernels

    found = kernels(KERNELS)
    assert found["ballot"] == ["int *", "int"]
    assert found["shared_sum"] == ["const float *", "float *", "int"]


def test_warp_votes_match_the_gpu(module):
    games = 5
    out = torch.zeros(games * 32 * 3, dtype=torch.int32)
    module.launch("ballot", [out, games], games * 32, threads=64)
    for thread, (odd, low, rank) in enumerate(out.view(-1, 3).tolist()):
        game, lane = divmod(thread, 32)
        assert odd & 0xFFFFFFFF == 0xAAAAAAAA
        assert low == (1 << (game + 1)) - 1
        assert rank == bin(low & ((1 << lane) - 1)).count("1")


def test_shared_memory_and_block_barriers(module):
    data = torch.arange(4 * 128, dtype=torch.float32)
    out = torch.zeros(4)
    module.launch("shared_sum", [data, out, len(data)], len(data), threads=128)
    assert out.tolist() == [
        data[b * 128 : (b + 1) * 128].sum().item() for b in range(4)
    ]


def test_lanes_read_shared_state_as_in_lockstep(module):
    word = torch.tensor([7], dtype=torch.int32)
    seen = torch.zeros(32, dtype=torch.int32)
    module.launch("read_then_write", [word, seen], 32, threads=32)
    assert seen.tolist() == [7] * 32
    assert word.item() == 8


def test_lanes_at_different_votes_fail_loudly(module):
    out = torch.zeros(32, dtype=torch.int32)
    with pytest.raises(RuntimeError, match="different votes"):
        module.launch("diverge", [out], 32, threads=32)


def test_gpu_tensors_are_refused(module):
    if not torch.cuda.is_available():
        pytest.skip("needs CUDA")
    out = torch.zeros(32 * 3, dtype=torch.int32, device="cuda")
    with pytest.raises(ValueError, match="CPU tensors"):
        module.launch("ballot", [out, 1], 32, threads=32)
