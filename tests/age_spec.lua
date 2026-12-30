---Reads the entire contents of a file in binary mode
---@param path string The path to the file to read
---@return string|nil The entire contents of the file as a string, or nil if the file cannot be opened
local function read_file(path)
    local file = io.open(path, "rb") -- r read mode and b binary mode
    if not file then
        return nil
    end
    local content = file:read("*a") -- *a or *all reads the whole file
    file:close()
    return content
end

describe("age", function()
    it("can load the first line with no newline characters", function()
        assert.are.equal("ABC123", require("age").get("tests/test_api_key.txt.age", "tests/test.txt"))
    end)

    it("can load the lines into a list and get the first value", function()
        assert.are.equal("ABC123", require("age").list("tests/test_api_key.txt.age", "tests/test.txt")[1])
    end)

    it("can get the second value in the list", function()
        assert.are.equal("XYZ789", require("age").list("tests/test_api_keys.txt.age", "tests/test.txt")[2])
    end)

    it("can get the data from an age encrypted json file", function()
        local content = read_file("tests/test_api_keys.json")
        assert.is_not_nil(content)
        assert.are.same(
            vim.json.decode(content),
            require("age").from_json("tests/test_api_keys.json.age", "tests/test.txt")
        )
    end)

    it("can get the data from an sops encrypted json file", function()
        local prev_key_file = vim.env.SOPS_AGE_KEY_FILE
        vim.env.SOPS_AGE_KEY_FILE = "tests/test.txt"
        local ok, err = pcall(function()
            assert.are.same(
                vim.json.decode(read_file("tests/test_api_keys.json")),
                require("age").from_sops("tests/sops_api_keys.json")
            )
        end)
        vim.env.SOPS_AGE_KEY_FILE = prev_key_file
        assert.is_true(ok, err)
    end)

    it("can get the data from an sops encrypted yaml file", function()
        local prev_key_file = vim.env.SOPS_AGE_KEY_FILE
        vim.env.SOPS_AGE_KEY_FILE = "tests/test.txt"
        local ok, err = pcall(function()
            assert.are.same(
                vim.json.decode(read_file("tests/test_api_keys.json")),
                require("age").from_sops("tests/sops_api_keys.yaml")
            )
        end)
        vim.env.SOPS_AGE_KEY_FILE = prev_key_file
        assert.is_true(ok, err)
    end)

    it("expands env vars in SOPS_AGE_KEY_FILE when decrypting sops files", function()
        local age = require("age")
        local prev_key_file = vim.env.SOPS_AGE_KEY_FILE
        local prev_test_dir = vim.env.AGE_NVIM_TEST_DIR
        local prev_xdg = vim.env.XDG_CONFIG_HOME
        vim.env.XDG_CONFIG_HOME = "/tmp/age_nvim_nonexistent_xdg"
        vim.env.AGE_NVIM_TEST_DIR = vim.fn.getcwd()
        local ok, err = pcall(function()
            age.clear_cache()
            vim.env.SOPS_AGE_KEY_FILE = "$AGE_NVIM_TEST_DIR/tests/test.txt"
            assert.are.same(
                vim.json.decode(read_file("tests/test_api_keys.json")),
                age.from_sops("tests/sops_api_keys.yaml")
            )

            age.clear_cache()
            vim.env.SOPS_AGE_KEY_FILE = "${AGE_NVIM_TEST_DIR}/tests/test.txt"
            assert.are.same(
                vim.json.decode(read_file("tests/test_api_keys.json")),
                age.from_sops("tests/sops_api_keys.yaml")
            )
        end)
        vim.env.SOPS_AGE_KEY_FILE = prev_key_file
        vim.env.AGE_NVIM_TEST_DIR = prev_test_dir
        vim.env.XDG_CONFIG_HOME = prev_xdg
        assert.is_true(ok, err)
    end)

    it("returns nil when sops decryption fails", function()
        local prev_key_file = vim.env.SOPS_AGE_KEY_FILE
        local prev_xdg = vim.env.XDG_CONFIG_HOME
        vim.env.XDG_CONFIG_HOME = "/tmp/age_nvim_nonexistent_xdg"
        vim.env.SOPS_AGE_KEY_FILE = "/tmp/age_nvim_nonexistent_key.txt"
        local ok, err = pcall(function()
            assert.is_nil(require("age").from_sops("tests/sops_api_keys.yaml"))
        end)
        vim.env.SOPS_AGE_KEY_FILE = prev_key_file
        vim.env.XDG_CONFIG_HOME = prev_xdg
        assert.is_true(ok, err)
    end)

    it("returns nil when json decoding fails", function()
        -- test_api_key.txt.age decrypts to plain text 'ABC123', which is invalid JSON
        assert.is_nil(require("age").from_json("tests/test_api_key.txt.age", "tests/test.txt"))
    end)

    it("caches sops results and returns a fresh copy per call", function()
        local age = require("age")
        age.clear_cache()

        local prev_key_file = vim.env.SOPS_AGE_KEY_FILE
        local orig_system = vim.system
        local calls = 0
        vim.env.SOPS_AGE_KEY_FILE = "tests/test.txt"
        vim.system = function(...)
            calls = calls + 1
            return orig_system(...)
        end

        local ok, err = pcall(function()
            local first = age.from_sops("tests/sops_api_keys.yaml")
            assert.are.equal(1, calls)
            assert.is_not_nil(first)

            -- Mutating the returned table must not affect cached data
            first.example_key = "mutated"

            local second = age.from_sops("tests/sops_api_keys.yaml")
            assert.are.equal(1, calls)
            assert.are.equal("example_value", second.example_key)

            -- Clearing the cache forces a fresh sops invocation
            age.clear_cache()
            local third = age.from_sops("tests/sops_api_keys.yaml")
            assert.are.equal(2, calls)
            assert.are.equal("example_value", third.example_key)
        end)

        vim.system = orig_system
        vim.env.SOPS_AGE_KEY_FILE = prev_key_file
        assert.is_true(ok, err)
    end)
end)
