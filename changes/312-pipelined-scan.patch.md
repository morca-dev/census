**Faster table scans**: a scan asks for each file's columns as soon as that file's own footer is in, instead of waiting for the slowest footer of its group.
