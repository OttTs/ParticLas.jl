#=
Multithreading helpers

The particle and cell loops are split into `NUM_CHUNKS` chunks that are processed in parallel with
Polyester's `@batch` (no allocations, low overhead). Each chunk has its own random number generator:
the results only depend on the seed, not on the number of threads.
=#

"""Number of work chunks (≥ number of threads, more chunks → better load balancing)."""
const NUM_CHUNKS = 64

"""k-th of `nchunks` contiguous parts of 1:n."""
chunk(n, k, nchunks) = (div((k - 1) * n, nchunks) + 1):div(k * n, nchunks)

"""
Order in which `move_particles!` processes the chunks: iteration j works on chunk `CHUNK_ORDER[j]`.
`@batch` gives each thread a contiguous range of iterations. In this (bit-reversed) order, any such
range consists of chunks spread evenly over all particles, instead of neighboring ones. The particles
are sorted by cell, so the expensive ones near a body (wall hits) are in a few neighboring chunks,
which in their natural order would all go to one or two threads.
"""
const CHUNK_ORDER = let bits = trailing_zeros(NUM_CHUNKS)
    ispow2(NUM_CHUNKS) || error("NUM_CHUNKS must be a power of 2")
    [(bitreverse(j - 1) >>> (8 * sizeof(Int) - bits)) + 1 for j in 1:NUM_CHUNKS] # 1, 33, 17, 49, 9, …
end

"""One random number generator per chunk, seeded from `rng`."""
chunk_rngs(rng=Random.default_rng()) = [Xoshiro(rand(rng, UInt64)) for _ in 1:NUM_CHUNKS]

"""
    balance_cell_chunks!(bounds, mesh, n)

Split the cells into `length(bounds) - 1` chunks with about the same number of (sorted) particles:
chunk k is the cells `bounds[k]:bounds[k+1]-1`.
"""
function balance_cell_chunks!(bounds, mesh, n)
    nchunks = length(bounds) - 1
    ncells = length(mesh.cell_start) - 1
    bounds[1] = 1
    for k in 1:(nchunks - 1)
        # First cell whose particles start after the k-th fraction of all particles
        target = div(k * n, nchunks) + 1
        bounds[k + 1] = clamp(searchsortedfirst(mesh.cell_start, target), bounds[k], ncells + 1)
    end
    bounds[end] = ncells + 1
    return bounds
end
