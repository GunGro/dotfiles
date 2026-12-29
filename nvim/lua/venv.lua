-- Tools from a project's own .venv (uv), for the Python LSP servers and conform.
local M = {}

-- Path of `name` in the nearest .venv at or above `dir`, or nil.
function M.bin(dir, name)
	local root = dir and vim.fs.root(dir, ".venv")
	local path = root and (root .. "/.venv/bin/" .. name)
	return path and vim.fn.executable(path) == 1 and path or nil
end

return M
