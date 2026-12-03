There is a python script at `/app/reconcile.py` which reads payment transactions from a CSV file and returns a JSON summary. Currently the script is not working as expected, fix it according to the requirements below.

The script should take exactly one CSV file path as argument. The CSV contains `tx_id`, `timestamp`, `amount` and `status`. The output should be a JSON object containing `total_valid_amount`, `valid_count` and `failed_count` as numbers.

Only VALID transactions should be counted in the total amount and valid count, FAILED transactions in failed count and PENDING transactions should be ignored. Status should be case insensitive and extra spaces should be ignored.

There can be multiple records with the same transaction ID, consider only the latest record before calculating the summary. Timestamps can have different timezone offsets, so consider the actual time. If both represent the same instant, take the record appearing later in the CSV. Timestamps are in ISO 8601 format with timezone information and can contain up to six fractional second digits.

Round the final amount to two decimal places using half-up rounding. For a CSV with only headers, return all values as zero.

Invalid arguments or file paths should return exit code 2, invalid CSV data should return exit code 1 and successful execution should return 0. Error messages should go to stderr.

Keep the existing CLI and output format and use only Python standard library.
CSV records are not guaranteed to appear in chronological order. Older transaction records may arrive after newer records, but must not replace a record with a more recent timestamp.
