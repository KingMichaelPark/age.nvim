local M = {}

local sops_cache = {}

--- Expands environment variables (${VAR}, $VAR) and ~ in a file path
--- @param path string The file path to expand
--- @return string The expanded, normalized file path
local function expand_path(path)
    path = path:gsub("%${([%w_]+)}", function(var)
        return vim.env[var] or ("${" .. var .. "}")
    end)
    return vim.fs.normalize(path)
end

--- Safely decodes a JSON string into a Lua table
--- @param raw string|nil The JSON string to decode
--- @param source_label string Description of the source for error messages
--- @return table|nil Decoded JSON data, or nil if decoding fails
local function decode_json(raw, source_label)
    if not raw or raw == "" then
        return nil
    end
    local ok, decoded = pcall(vim.json.decode, raw)
    if not ok then
        vim.notify(
            "Failed to decode JSON from " .. source_label .. ": " .. tostring(decoded),
            vim.log.levels.ERROR,
            { title = "age.nvim" }
        )
        return nil
    end
    return decoded
end

--- Decrypts an age-encrypted file and returns its raw stdout content
--- @param secret_path string Path to the encrypted file
--- @param identity_filepath string Path to the age identity/key file
--- @return string|nil The decrypted content, or nil if operation fails
local function decrypt_age(secret_path, identity_filepath)
    if vim.fn.executable("age") == 0 then
        vim.notify("Age requires age to be installed and executable", vim.log.levels.ERROR, { title = "age.nvim" })
        return nil
    end

    secret_path = expand_path(secret_path)
    identity_filepath = expand_path(identity_filepath)

    local result = vim.system({
        "age",
        "--decrypt",
        "--identity",
        identity_filepath,
        secret_path,
    }, { text = true }):wait()

    if result.code ~= 0 then
        vim.notify(
            "Failed to decrypt age file: " .. (result.stderr or ""),
            vim.log.levels.ERROR,
            { title = "age.nvim" }
        )
        return nil
    end

    return result.stdout
end

--- Clears the in-memory SOPS decryption cache
function M.clear_cache()
    sops_cache = {}
end

-- Opens the provided file and returns the contents as a string
--- Decrypts and reads the contents of an age-encrypted file
--- @param secret_path string Path to the encrypted file
--- @param identity_filepath string Path to the age identity/key file
--- @param print_secret? boolean Optional flag to print the decrypted content
--- @return string|nil The decrypted content with trailing newline removed, or nil if operation fails
function M.get(secret_path, identity_filepath, print_secret)
    print_secret = print_secret or false
    local result = decrypt_age(secret_path, identity_filepath)
    if result == nil then
        return nil
    end
    if string.sub(result, -1) == "\n" then
        result = string.sub(result, 1, -2)
    end
    if print_secret then
        print(result)
    end
    return result
end

-- Opens the provided file and returns each row's value as a table entry
--- Decrypts and reads the contents of an age-encrypted file, returning each line as a table entry
--- @param secret_path string Path to the encrypted file
--- @param identity_filepath string Path to the age identity/key file
--- @param print_secret? boolean Optional flag to print the decrypted content
--- @return table|nil Table containing each line of the decrypted content as separate entries, or nil if operation fails
function M.list(secret_path, identity_filepath, print_secret)
    print_secret = print_secret or false
    local result = decrypt_age(secret_path, identity_filepath)
    if result == nil then
        return nil
    end
    local results = {}
    for w in string.gmatch(result, "([^\n]+)") do
        table.insert(results, w)
    end
    if print_secret then
        print(vim.inspect(results))
    end
    return results
end

--- Decrypts an age-encrypted JSON file and returns its parsed contents
--- @param secret_path string Path to the encrypted JSON file
--- @param identity_filepath string Path to the age identity/key file
--- @param print_secret? boolean Optional flag to print the decoded content
--- @return table|nil Table containing the decoded JSON data, or nil if operation fails
function M.from_json(secret_path, identity_filepath, print_secret)
    print_secret = print_secret or false
    local result = decrypt_age(secret_path, identity_filepath)
    if result == nil then
        return nil
    end
    local results = decode_json(result, secret_path)
    if results ~= nil and print_secret then
        print(vim.inspect(results))
    end
    return results
end

--- Decrypts a SOPS-encrypted file (JSON, YAML, etc.) and returns its parsed contents.
--- Results are cached in memory per file (invalidated automatically when file mtime or SOPS_AGE_KEY_FILE changes).
--- @param secret_path string Path to the SOPS-encrypted file
--- @param print_secret boolean Optional flag to print the decoded content
--- @return table|nil Table containing the decoded data, or nil if operation fails
function M.from_sops(secret_path, print_secret)
    print_secret = print_secret or false

    if vim.fn.executable("sops") == 0 then
        vim.notify("Age requires sops to be installed and executable", vim.log.levels.ERROR, { title = "age.nvim" })
        return nil
    end

    secret_path = expand_path(secret_path)

    local key_file = vim.env.SOPS_AGE_KEY_FILE
    local expanded_key_file = nil
    if key_file and key_file ~= "" then
        expanded_key_file = expand_path(key_file)
    end

    local abs_path = vim.fn.fnamemodify(secret_path, ":p")
    local abs_key_file = expanded_key_file and vim.fn.fnamemodify(expanded_key_file, ":p") or ""
    local stat = vim.uv.fs_stat(secret_path)
    local mtime = stat and (stat.mtime.sec .. ":" .. stat.mtime.nsec) or nil
    local cache_key = abs_path .. "\0" .. abs_key_file

    local cached = sops_cache[cache_key]
    if cached and mtime and cached.mtime == mtime then
        local results = vim.deepcopy(cached.data)
        if print_secret then
            print(vim.inspect(results))
        end
        return results
    end

    local cmd = { "sops", "--decrypt", "--output-type", "json", secret_path }
    local opts = { text = true }
    if expanded_key_file then
        opts.env = { SOPS_AGE_KEY_FILE = expanded_key_file }
    end

    local result = vim.system(cmd, opts):wait()
    if result.code ~= 0 then
        vim.notify(
            "Failed to decrypt SOPS file: " .. (result.stderr or ""),
            vim.log.levels.ERROR,
            { title = "age.nvim" }
        )
        return nil
    end

    local results = decode_json(result.stdout, secret_path)
    if results == nil then
        return nil
    end

    if mtime then
        sops_cache[cache_key] = {
            mtime = mtime,
            data = vim.deepcopy(results),
        }
    end

    if print_secret then
        print(vim.inspect(results))
    end
    return results
end

return M
