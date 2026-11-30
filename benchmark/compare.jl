#=
Compare two result files of the same benchmark (rows are matched in order).

    julia benchmark/compare.jl kernels baseline <label>   # results/kernels_baseline.csv vs kernels_<label>.csv
    julia benchmark/compare.jl sim baseline <label>
=#
using Printf

function read_csv(path)
    lines = filter(l -> !startswith(l, "#"), readlines(path))
    header = split(lines[1], ",")
    return header, [split(l, ",") for l in lines[2:end]]
end

name, old, new = ARGS
dir = joinpath(@__DIR__, "results")
header, rows_old = read_csv(joinpath(dir, "$(name)_$(old).csv"))
header_new, rows_new = read_csv(joinpath(dir, "$(name)_$(new).csv"))
time_col = findfirst(==("median_ms"), header)
key_cols = 1:(time_col - 1)

@printf("%-40s %12s %12s %9s\n", join(header[key_cols], " / "), "$old ms", "$new ms", "speedup")
for r_old in rows_old
    key = r_old[key_cols]
    # Match by key; for measured particle counts (sim), match the other key columns in order
    i = findfirst(r -> r[key_cols] == key, rows_new)
    isnothing(i) && continue
    t_old, t_new = parse(Float64, r_old[time_col]), parse(Float64, rows_new[i][time_col])
    @printf("%-40s %12.3f %12.3f %8.2f×\n", join(key, " / "), t_old, t_new, t_old / t_new)
end
