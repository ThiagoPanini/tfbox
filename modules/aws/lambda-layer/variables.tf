variable "name" {
  description = "Layer name."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[0-9A-Za-z_-]{1,140}$", var.name))
    error_message = "name must have from 1 to 140 characters: only letters, digits, hyphens and underscores."
  }
}

variable "requirements" {
  description = "Python packages of the layer, each one as a line of a pip requirements file, such as `requests==2.32.5`."
  type        = set(string)
  nullable    = false

  validation {
    condition     = anytrue([for line in var.requirements : can(regex("^\\s*[0-9A-Za-z]", line))])
    error_message = "requirements must have at least one package."
  }
}

variable "compatible_runtimes" {
  description = "Python runtimes that can use the layer, such as `python3.13`. Each one gets its own copy of the packages."
  type        = set(string)
  nullable    = false

  validation {
    condition     = length(var.compatible_runtimes) > 0 && alltrue([for runtime in var.compatible_runtimes : can(regex("^python3\\.[0-9]+$", runtime))])
    error_message = "compatible_runtimes must have at least one runtime, and only Python ones, such as \"python3.13\"."
  }
}

variable "compatible_architectures" {
  description = "Architectures that can use the layer: `x86_64`, `arm64` or, if no package has compiled code, both."
  type        = set(string)
  default     = ["x86_64"]
  nullable    = false

  validation {
    condition     = length(var.compatible_architectures) > 0 && length(setsubtract(var.compatible_architectures, ["x86_64", "arm64"])) == 0
    error_message = "compatible_architectures must have \"x86_64\", \"arm64\" or both."
  }
}

variable "description" {
  description = "Description of the layer version, with up to 256 characters, or null to have none."
  type        = string
  default     = null

  validation {
    condition     = try(length(var.description) <= 256, true)
    error_message = "description must have at most 256 characters."
  }
}

variable "license_info" {
  description = "License of the layer: an SPDX identifier, a URL or the full text, with up to 512 characters. Null to have none."
  type        = string
  default     = null

  validation {
    condition     = try(length(var.license_info) <= 512, true)
    error_message = "license_info must have at most 512 characters."
  }
}
