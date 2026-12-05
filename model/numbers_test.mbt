///|
test "integer and floating point limits survive via little endian bytes and ASCII" {
  for
    (dtype, decimal, raw) in [
      ("UInt8", "255", b"\xff"),
      ("Int8", "-128", b"\x80"),
      ("UInt16", "65534", b"\xfe\xff"),
      ("Int16", "-32768", b"\x00\x80"),
      ("UInt32", "4294967295", b"\xff\xff\xff\xff"),
      ("Int32", "-2147483648", b"\x00\x00\x00\x80"),
      ("Int64", "-9223372036854775808", b"\x00\x00\x00\x00\x00\x00\x00\x80"),
      ("UInt64", "18446744073709551615", b"\xff\xff\xff\xff\xff\xff\xff\xff"),
      ("Float32", "-1.25", b"\x00\x00\xa0\xbf"),
      ("Float64", "3.5", b"\x00\x00\x00\x00\x00\x00\x0c\x40"),
    ] {
    let a = @model.DataArray::from_ascii("x", dtype, 1, decimal)
    assert_eq(a.data, raw)
    assert_eq(a.to_ascii(), decimal)
  }
  let a = @model.DataArray::from_ascii("x", "Int64", 2, "\n\t2   -3\r")
  assert_eq(a.integers(), [2, -3])
  assert_eq(@model.int_array("ids", [2, -3], "Int64").data, a.data)
}

///|
test "invalid numeric range, array layout, and topology conversions raise" {
  for
    (dtype, text) in [
      ("UInt8", "-1"),
      ("Int8", "128"),
      ("Int16", "-32769"),
      ("UInt16", "65536"),
      ("UInt32", "4294967296"),
      ("UInt64", "18446744073709551616"),
      ("Int64", "9223372036854775808"),
      ("Unrecognized", "0"),
    ] {
    @test.assert_raise(() => @model.DataArray::from_ascii("a", dtype, 1, text))
  }
  @test.assert_raise(() => @model.DataArray::from_ascii("x", "Int32", 0, ""))
  @test.assert_raise(() => @model.DataArray::from_ascii("x", "Int32", 3, "1 2"))
  let a = @model.DataArray::from_ascii("x", "UInt64", 1, "2147483648")
  @test.assert_raise(() => a.integers())
  @test.assert_raise(() => a.value_text(-1))
  @test.assert_raise(() => a.value_text(2147483647))
  let f = @model.DataArray::from_ascii("x", "Float32", 1, "1.25")
  @test.assert_raise(() => f.integers())
}

///|
test "ASCII preserves floating signed zero and understands nonfinite results" {
  for dtype in ["Float32", "Float64"] {
    let a = @model.DataArray::from_ascii("x", dtype, 1, "-0 nan inf -inf")
    assert_eq(a.value_text(0), "-0")
    assert_eq(
      @model.DataArray::from_ascii("x", dtype, 1, a.to_ascii()).data,
      a.data,
    )
  }
}

///|
test "construct sparse named components and validate the VTK IdType marker" {
  let a = @model.DataArray::from_ascii(
    "ids",
    "Int64",
    2,
    "1 2",
    component_names={ 1: "local" },
    id_type=true,
  )
  assert_eq(a.component_names.get(1), Some("local"))
  assert_true(a.id_type)
  @test.assert_raise(() => {
    @model.DataArray::from_ascii("x", "Int32", 2, "", component_names={
      2: "bad",
    })
  })
  @test.assert_raise(() => {
    @model.DataArray::from_ascii("x", "Float32", 1, "1", id_type=true)
  })
}

///|
test "finite VTK ASCII rejects every nonfinite value in both float widths" {
  for dtype in ["Float32", "Float64"] {
    for token in ["nan", "inf", "-inf"] {
      let a = @model.DataArray::from_ascii("sigma", dtype, 1, token)
      @test.assert_raise(() => a.to_ascii(finite_only=true))
    }
  }
}
