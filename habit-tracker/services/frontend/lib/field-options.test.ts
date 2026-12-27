// [review:need-review] PHASE-03/335
// summary: tests of reading the answers of a select field from both stored forms
import { describe, expect, it } from 'bun:test';
import { selectOptions } from './field-options';

describe('selectOptions', () => {
  it('reads a comma list', () => {
    expect(selectOptions('плохо, средне,отлично,')).toEqual(['плохо', 'средне', 'отлично']);
  });

  it('reads the JSON array the phone writes, commas inside answers included', () => {
    expect(selectOptions('["0,5 л","1 л"]')).toEqual(['0,5 л', '1 л']);
  });

  it('takes a text that only looks like JSON as a comma list', () => {
    expect(selectOptions('[a], b')).toEqual(['[a]', 'b']);
  });

  it('has no answers without options', () => {
    expect(selectOptions(null)).toEqual([]);
    expect(selectOptions('')).toEqual([]);
  });
});
