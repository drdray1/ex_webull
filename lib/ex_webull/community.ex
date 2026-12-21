defmodule ExWebull.Community do
  @moduledoc """
  Community endpoints — `/market-data/communities/*` (added to the
  v3 API in September 2026).

  Covers community posts and threaded comments, the community's
  hot-ticker rankings, and the signed-in user's own posts. Images are
  URL references only: `:images` arrays hold HTTP(S) URLs of media
  hosted elsewhere; there is no upload here.

  Required fields (`:title`, `:content`, `:post_id`, and the post
  detail's `:post_id`/`:post_key`) raise `ArgumentError` when missing.
  Optional keyword parameters (`:images`, `:symbols`, `:size`,
  `:sort`, `:pagination_key`, ...) pass straight through, so `nil`
  values are dropped and the server applies its own defaults.

  ## Client

      md = ExWebull.Client.new_market_data("app_key", "app_secret")

      {:ok, post} = ExWebull.Community.create_post(md, "Hello", "Body text")
      {:ok, hot}  = ExWebull.Community.stock_rankings(md)
  """

  alias ExWebull.Request

  @type client :: Req.Request.t()
  @type response :: {:ok, term()} | {:error, term()}

  @posts_create_path "/market-data/communities/posts/create"
  @comments_create_path "/market-data/communities/comments/create"
  @stock_rankings_path "/market-data/communities/stock-rankings/list"
  @posts_by_symbol_path "/market-data/communities/posts/symbols/list"
  @post_detail_path "/market-data/communities/posts/get"
  @my_posts_path "/market-data/communities/my-posts/list"

  @doc """
  Publishes a community post
  (`POST /market-data/communities/posts/create`).

  Required fields and the optional attachments can be given
  positionally or together as one map/keyword attribute set:

      ExWebull.Community.create_post(md, "My title", "My body")

      ExWebull.Community.create_post(md, "My title", "My body",
        images: ["https://example.com/chart.png"],
        symbols: ["TSLA", "NVDA"]
      )

      ExWebull.Community.create_post(md, %{
        title: "My title",
        content: "My body",
        symbols: ["TSLA"]
      })

  ## Options

    - `:images` — list of HTTP(S) URL strings attached to the post.
      URL references only; there is no upload endpoint.
    - `:symbols` — list of ticker symbols the post discusses.

  Raises `ArgumentError` when `:title` or `:content` is missing or
  blank.
  """
  @spec create_post(
          client(),
          String.t() | map() | keyword() | nil,
          String.t() | nil,
          keyword()
        ) :: response()
  def create_post(client, title \\ nil, content \\ nil, opts \\ []) do
    {title, content, opts} = flatten_post_attrs(title, content, opts)

    if blank?(title) do
      raise ArgumentError, "ExWebull.Community.create_post requires a non-empty :title"
    end

    if blank?(content) do
      raise ArgumentError, "ExWebull.Community.create_post requires a non-empty :content"
    end

    Request.post(client, @posts_create_path, %{
      title: title,
      content: content,
      images: Keyword.get(opts, :images),
      symbols: Keyword.get(opts, :symbols)
    })
  end

  @doc """
  Creates a comment on a community post
  (`POST /market-data/communities/comments/create`).

  `post_id` is required; the attachments and context are optional and
  can also be passed as one map/keyword attribute set:

      ExWebull.Community.create_comment(md, post_id)

      ExWebull.Community.create_comment(md, post_id,
        content: "Nice write-up",
        images: ["https://example.com/quote.png"],
        parent_comment_id: parent_comment_id
      )

      ExWebull.Community.create_comment(md, %{
        post_id: post_id,
        content: "Nice write-up"
      })

  ## Options

    - `:content` — comment body; omit for a bare comment with no text.
    - `:images` — list of HTTP(S) URL strings attached to the comment.
      URL references only; there is no upload endpoint.
    - `:parent_comment_id` — id of the comment being replied to; omit
      for a top-level comment.

  Raises `ArgumentError` when `:post_id` is missing or blank.
  """
  @spec create_comment(
          client(),
          String.t() | map() | keyword() | nil,
          keyword() | map()
        ) :: response()
  def create_comment(client, post_id \\ nil, opts \\ []) do
    {post_id, opts} = flatten_comment_attrs(post_id, opts)

    if blank?(post_id) do
      raise ArgumentError, "ExWebull.Community.create_comment requires a :post_id"
    end

    Request.post(client, @comments_create_path, %{
      post_id: post_id,
      content: Keyword.get(opts, :content),
      images: Keyword.get(opts, :images),
      parent_comment_id: Keyword.get(opts, :parent_comment_id)
    })
  end

  @doc """
  The hot tickers the community is watching
  (`GET /market-data/communities/stock-rankings/list`).

  The ranking is scoped to the calling account by the request headers
  alone — this endpoint takes no query parameters. For exchange-wide
  ranked lists, see `ExWebull.MarketData.Screener`.

      {:ok, rankings} = ExWebull.Community.stock_rankings(md)
  """
  @spec stock_rankings(client()) :: response()
  def stock_rankings(client), do: Request.get(client, @stock_rankings_path)

  @doc """
  Community posts that discuss a ticker
  (`GET /market-data/communities/posts/symbols/list`).

      ExWebull.Community.posts_by_symbol(md, symbol: "TSLA")

      ExWebull.Community.posts_by_symbol(md,
        symbol: "TSLA",
        size: 50,
        sort: "MOST_LIKES",
        pagination_key: key
      )

  ## Options

    - `:symbol` — restrict the list to one ticker; omit to page
      through all symbols.
    - `:size` — page size; the server defaults to 20.
    - `:sort` — `"LATEST"`, `"MOST_LIKES"`, or `"MOST_COMMENTS"`
      (the server default).
    - `:pagination_key` — cursor from the previous response's body;
      pass it back unchanged for the next page.
  """
  @spec posts_by_symbol(client(), keyword()) :: response()
  def posts_by_symbol(client, opts \\ []) do
    Request.get(client, @posts_by_symbol_path,
      symbol: Keyword.get(opts, :symbol),
      size: Keyword.get(opts, :size),
      sort: Keyword.get(opts, :sort),
      pagination_key: Keyword.get(opts, :pagination_key)
    )
  end

  @doc """
  One community post
  (`GET /market-data/communities/posts/get`).

  Exactly one of the two identifiers is required — pass at least one;
  with neither, `ArgumentError` is raised:

    - `:post_id` — the post's id, e.g. the body returned by
      `create_post/4`. A bare post id string is shorthand for it.
    - `:post_key` — the share-key cursor the feed endpoints return.

      ExWebull.Community.post_detail(md, post_id: "POST-ID")
      ExWebull.Community.post_detail(md, "POST-ID")
      ExWebull.Community.post_detail(md, post_key: key_from_feed)
  """
  @spec post_detail(client(), String.t() | keyword() | map()) :: response()
  def post_detail(client, opts \\ []) do
    {post_id, opts} =
      case opts do
        id when is_binary(id) -> {id, []}
        nil -> {nil, []}
        other -> {fetch_attr(other, :post_id), other}
      end

    post_key = fetch_attr(opts, :post_key)

    if blank?(post_id) and blank?(post_key) do
      raise ArgumentError,
            "ExWebull.Community.post_detail requires either :post_id or " <>
              ":post_key (pass at least one)"
    end

    Request.get(client, @post_detail_path,
      post_id: post_id,
      post_key: post_key
    )
  end

  @doc """
  The signed-in user's own community posts
  (`GET /market-data/communities/my-posts/list`).

      ExWebull.Community.my_posts(md)

      ExWebull.Community.my_posts(md, size: 50, pagination_key: key)

  ## Options

    - `:size` — page size; the server defaults to 20.
    - `:pagination_key` — cursor from the previous response's body;
      pass it back unchanged for the next page.
  """
  @spec my_posts(client(), keyword()) :: response()
  def my_posts(client, opts \\ []) do
    Request.get(client, @my_posts_path,
      size: Keyword.get(opts, :size),
      pagination_key: Keyword.get(opts, :pagination_key)
    )
  end

  # `create_post/4` and `create_comment/3` accept required and optional
  # fields together in one map or keyword (e.g.
  # `create_post(client, %{title: ..., content: ...})`); the helpers
  # normalise that into the positional form so there is a single
  # implementation.

  defp flatten_post_attrs(title, content, opts) do
    if binary_or_nil?(title) do
      {title, content, opts}
    else
      {fetch_attr(title, :title), fetch_attr(title, :content),
       merge_attrs(title, opts, [:images, :symbols])}
    end
  end

  defp flatten_comment_attrs(post_id, opts) do
    if binary_or_nil?(post_id) do
      {post_id, opts}
    else
      {fetch_attr(post_id, :post_id),
       merge_attrs(post_id, opts, [
         :content,
         :images,
         :parent_comment_id
       ])}
    end
  end

  defp binary_or_nil?(value), do: is_binary(value) or is_nil(value)

  defp fetch_attr(attrs, key) when is_map(attrs) do
    Map.get(attrs, key) || Map.get(attrs, to_string(key))
  end

  defp fetch_attr(attrs, key) when is_list(attrs) do
    if Keyword.keyword?(attrs), do: Keyword.get(attrs, key)
  end

  defp fetch_attr(_, _), do: nil

  defp merge_attrs(attrs, opts, keys) do
    extra =
      for key <- keys, value = fetch_attr(attrs, key), not is_nil(value), do: {key, value}

    Keyword.merge(opts, extra)
  end

  defp blank?(nil), do: true
  defp blank?(value) when is_binary(value), do: String.trim(value) == ""
  defp blank?(_), do: false
end
